-- Step 6 of the next version, the people of the platform (TFAI-DEC-NEXT-006). Executed by tfai_migrator; functions owned by tfai_svc.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- registration without an invitation (R-215, R-216) -------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_terms_now() RETURNS public.tfai_terms LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT t FROM public.tfai_terms t ORDER BY t.version DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_registered_today() RETURNS integer LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT count(*)::int FROM public.tfai_account_self a WHERE (a.registered_at AT TIME ZONE 'America/Toronto')::date = public.tfai_today()
$fn$;
-- an address belongs to one account only: a user, a CPA, an owner or a person who registered
CREATE FUNCTION public.tfai_gmail_known(p_key text) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.gmail_key = p_key) OR EXISTS (SELECT 1 FROM public.tfai_cpa_account a WHERE a.gmail_key = p_key)
      OR EXISTS (SELECT 1 FROM public.tfai_account_self s WHERE s.gmail_key = p_key)
      OR EXISTS (SELECT 1 FROM public.auth_user u WHERE u.username NOT LIKE 'client:%' AND p_key IN (public.tfai_gmail_key(u.username), public.tfai_gmail_key(u.email)))
$fn$;
-- after a restore the connections are gone: an account that a person opened alone finds back by its address, as a user and a CPA do
CREATE FUNCTION public.tfai_self_link(p_subject_sha256 text, p_email text) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  a public.tfai_account_self;
  n public.tfai_connection;
BEGIN
  IF public.tfai_gmail_key(p_email) IS NULL THEN RETURN NULL; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-signin:' || p_subject_sha256, 0));
  SELECT * INTO a FROM public.tfai_account_self s WHERE s.gmail_key = public.tfai_gmail_key(p_email);
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = a.user_id AND u.is_active) THEN RETURN 'E-SIGNIN-UNKNOWN'; END IF;
  SELECT * INTO n FROM public.tfai_connection c WHERE c.provider = 'GOOGLE' AND c.subject_sha256 = p_subject_sha256 ORDER BY c.revoked_at DESC NULLS FIRST LIMIT 1;
  -- only the same Google account comes back; the same address in another account is another person
  IF n.id IS NULL OR n.user_id <> a.user_id THEN RETURN 'E-SELF-BOUND'; END IF;
  IF n.revoked_at IS NOT NULL THEN INSERT INTO public.tfai_connection (user_id, provider, subject_sha256) VALUES (a.user_id, 'GOOGLE', p_subject_sha256); END IF;
  RETURN 'LINKED';
END
$fn$;
-- a person nobody knows signed in: NULL = nothing to offer here; otherwise the code for the page
CREATE FUNCTION public.tfai_registration_begin(p_subject_sha256 text, p_token_sha256 text, p_email text) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  IF public.tfai_edition() <> 'PLATFORM' OR public.tfai_gmail_key(p_email) IS NULL OR length(p_email) > 120 OR public.tfai_gmail_known(public.tfai_gmail_key(p_email)) THEN RETURN NULL; END IF;
  IF NOT coalesce((SELECT s.self_registration FROM public.tfai_platform_setting s WHERE s.id = 1), false) OR (public.tfai_terms_now()).version IS NULL THEN RETURN 'E-REGISTER-CLOSED'; END IF;  -- nothing is stored
  DELETE FROM public.tfai_registration r WHERE r.made_at < v_now - interval '15 minutes' OR r.subject_sha256 = p_subject_sha256;
  INSERT INTO public.tfai_registration (token_sha256, subject_sha256, gmail, made_at) VALUES (p_token_sha256, p_subject_sha256, lower(btrim(p_email)), v_now);
  RETURN 'E-REGISTER-OPEN';
END
$fn$;
CREATE FUNCTION public.tfai_web_register_form(p_binding jsonb, p_token_sha256 text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_registration;
  t public.tfai_terms := public.tfai_terms_now();
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN '{"ok": false, "code": "E-BINDING-MISMATCH"}'; END IF;
  SELECT * INTO r FROM public.tfai_registration x WHERE x.token_sha256 = coalesce(p_token_sha256, '') AND x.made_at > public.tfai_clock() - interval '15 minutes';
  IF NOT FOUND THEN RETURN '{"ok": false, "code": "E-REGISTER-ENDED"}'; END IF;
  RETURN jsonb_build_object('ok', true, 'gmail', r.gmail, 'terms', jsonb_build_object('version', t.version, 'body', t.body, 'published_at', t.published_at));
END
$fn$;
CREATE FUNCTION public.tfai_web_terms(p_binding jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t public.tfai_terms := public.tfai_terms_now();
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN '{"ok": false, "code": "E-BINDING-MISMATCH"}'; END IF;
  RETURN jsonb_build_object('ok', true, 'terms', CASE WHEN t.version IS NOT NULL THEN jsonb_build_object('version', t.version, 'body', t.body, 'published_at', t.published_at) END);
END
$fn$;
CREATE FUNCTION public.tfai_web_register(p_binding jsonb, p_token_sha256 text, p_session_sha256 text, p_csrf_sha256 text, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
  v_now timestamptz := public.tfai_clock();
  v_name text := btrim(coalesce(p ->> 'name', ''));
  r public.tfai_registration;
  s public.tfai_platform_setting;
  t public.tfai_terms;
  v_uid integer;
  v_con uuid;
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  IF coalesce(p_session_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_csrf_sha256, '') !~ '^[0-9a-f]{64}$' OR p_session_sha256 = coalesce(p_token_sha256, '') THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));  -- the addresses of all accounts are compared with each other, and the number of a day is counted once
  SELECT * INTO r FROM public.tfai_registration x WHERE x.token_sha256 = coalesce(p_token_sha256, '') AND x.made_at > v_now - interval '15 minutes' FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"ok": false, "code": "E-REGISTER-ENDED"}'; END IF;
  SELECT * INTO s FROM public.tfai_platform_setting x WHERE x.id = 1;
  t := public.tfai_terms_now();
  IF public.tfai_edition() <> 'PLATFORM' OR NOT coalesce(s.self_registration, false) OR t.version IS NULL THEN RETURN '{"ok": false, "code": "E-REGISTER-CLOSED"}'; END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 OR v_name ~ '[[:cntrl:]<>]' THEN RETURN '{"ok": false, "code": "E-INPUT-TEXT", "detail": {"field": "name", "min": 2, "max": 120}}'; END IF;
  IF coalesce(p ->> 'terms_version', '') <> t.version::text THEN RETURN '{"ok": false, "code": "E-REGISTER-TERMS", "detail": {"field": "terms_version"}}'; END IF;
  IF public.tfai_registered_today() >= s.registrations_per_day THEN RETURN '{"ok": false, "code": "E-REGISTER-LIMIT"}'; END IF;
  IF public.tfai_gmail_known(public.tfai_gmail_key(r.gmail)) OR EXISTS (SELECT 1 FROM public.tfai_connection c WHERE c.provider = 'GOOGLE' AND c.subject_sha256 = r.subject_sha256) THEN RETURN '{"ok": false, "code": "E-PERSON-GMAIL-TAKEN"}'; END IF;
  INSERT INTO public.auth_user (username, email, password, first_name, last_name, is_active, is_staff, is_superuser, date_joined)
  VALUES ('owner:' || gen_random_uuid(), r.gmail, '!', v_name, '', true, false, false, clock_timestamp()) RETURNING id INTO v_uid;
  INSERT INTO public.tfai_connection (user_id, provider, subject_sha256) VALUES (v_uid, 'GOOGLE', r.subject_sha256) RETURNING id INTO v_con;
  INSERT INTO public.tfai_entitlement (user_id, kind, granted_by_id) VALUES (v_uid, 'COMPANY_CREATE', v_uid);
  INSERT INTO public.tfai_account_self (user_id, name, gmail, gmail_key, registered_at) VALUES (v_uid, v_name, r.gmail, public.tfai_gmail_key(r.gmail), v_now);
  INSERT INTO public.tfai_terms_acceptance (user_id, version, accepted_at) VALUES (v_uid, t.version, v_now);
  DELETE FROM public.tfai_registration x WHERE x.token_sha256 = r.token_sha256;
  INSERT INTO public.tfai_web_session (token_sha256, user_id, connection_id, csrf_sha256, deploy_epoch, expires_at)
  VALUES (p_session_sha256, v_uid, v_con, p_csrf_sha256, (SELECT i.deploy_epoch FROM public.tfai_instance i WHERE i.id = 1), clock_timestamp() + interval '8 hours');
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'USER', 'ACCOUNT_REGISTERED', 'user:' || v_uid, jsonb_build_object('terms', t.version)),
         (NULL, v_uid, 'USER', 'WEB_SESSION_OPENED', 'connection:' || v_con, jsonb_build_object('channel', 'APP'));
  RETURN jsonb_build_object('ok', true, 'user_id', v_uid::text);
END
$fn$;
-- the terms are published as they are: a text with numbers in it is not changed, so it does not go through the check of the notes
CREATE FUNCTION public.tfai_terms_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_body text := btrim(replace(coalesce(p ->> 'body', ''), E'\r\n', E'\n'), E' \n\t');
  t public.tfai_terms;
  v_no integer;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF jsonb_typeof(p -> 'body') IS DISTINCT FROM 'string' OR length(v_body) NOT BETWEEN 200 AND 60000 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "body", "min": 200, "max": 60000}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));
  t := public.tfai_terms_now();
  v_no := coalesce(t.version, 0);
  IF t.body IS DISTINCT FROM v_body THEN
    v_no := v_no + 1;
    INSERT INTO public.tfai_terms (version, body, published_by_id, published_at) VALUES (v_no, v_body, p_user, public.tfai_clock());
    PERFORM public.tfai_audit(NULL::uuid, p_user, 'TERMS_PUBLISHED', 'terms:' || v_no, jsonb_build_object('version', v_no));
  END IF;
  RETURN jsonb_build_object('version', v_no);
END
$fn$;

-- messages of a company -----------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_message_side(p_company uuid, p_user bigint) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE m.role WHEN 'CPA' THEN 'CPA' ELSE 'USER' END FROM public.tfai_membership m WHERE m.company_id = p_company AND m.user_id = p_user AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'CPA', 'CLIENT')
$fn$;
CREATE FUNCTION public.tfai_message_unread(p_company uuid, p_user bigint) RETURNS integer LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT count(*)::int FROM public.tfai_message m WHERE m.company_id = p_company AND m.state = 'SENT' AND m.from_id <> p_user
     AND m.made_at > coalesce((SELECT s.seen_at FROM public.tfai_message_seen s WHERE s.company_id = p_company AND s.user_id = p_user), '-infinity')
$fn$;
CREATE FUNCTION public.tfai_message_list_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_side text;
  v_seen timestamptz;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_message_side(p_company, p_user);
  SELECT s.seen_at INTO v_seen FROM public.tfai_message_seen s WHERE s.company_id = p_company AND s.user_id = p_user;
  RETURN jsonb_build_object('side', v_side, 'unread', public.tfai_message_unread(p_company, p_user), 'others', EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = p_company AND m.status = 'ACTIVE' AND m.user_id <> p_user),
    'open_questions', (SELECT count(*) FROM public.tfai_message q WHERE q.company_id = p_company AND q.kind = 'QUESTION' AND NOT EXISTS (SELECT 1 FROM public.tfai_message a WHERE a.company_id = p_company AND a.answer_to = q.id AND a.state = 'SENT')),
    'messages', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('message_id', m.id, 'kind', m.kind, 'side', m.side, 'from', public.tfai_person_name(m.from_id), 'you', m.from_id = p_user, 'at', m.made_at, 'body', m.body,
          'new', CASE WHEN m.from_id <> p_user AND m.made_at > coalesce(v_seen, '-infinity') THEN true END,
          'answer_to', m.answer_to,
          'answered', CASE WHEN m.kind = 'QUESTION' THEN coalesce(a.state = 'SENT', false) END,
          'draft', CASE WHEN m.kind = 'QUESTION' AND v_side = 'CPA' AND a.state = 'DRAFT' THEN a.body END)) ORDER BY m.made_at, m.id), '[]'::jsonb)
        FROM (SELECT * FROM public.tfai_message z WHERE z.company_id = p_company AND z.state = 'SENT' ORDER BY z.made_at DESC, z.id DESC LIMIT 100) m
        LEFT JOIN public.tfai_message a ON a.company_id = p_company AND a.answer_to = m.id));
END
$fn$;
CREATE FUNCTION public.tfai_message_add_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_side text;
  v_body text;
  v_id bigint;
  v_ask boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  v_side := public.tfai_message_side(p_company, p_user);
  IF v_side IS NULL THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'question' AND jsonb_typeof(p -> 'question') <> 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "question"}'); END IF;
  v_ask := coalesce((p ->> 'question')::boolean, false) AND v_side = 'USER';
  v_body := public.tfai_note_text(p, 'body', 4000);
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = p_company AND m.status = 'ACTIVE' AND m.user_id <> p_user)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.company_id = p_company AND k.gmail_key IS NOT NULL AND k.state = 'ACTIVE') THEN PERFORM public.tfai_refuse('E-MESSAGE-NOBODY', '{"field": "body"}'); END IF;
  INSERT INTO public.tfai_message (company_id, from_id, side, kind, state, body, made_at) VALUES (p_company, p_user, v_side, CASE WHEN v_ask THEN 'QUESTION' ELSE 'MESSAGE' END, 'SENT', v_body, public.tfai_clock()) RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'MESSAGE_WRITTEN', 'message:' || v_id, jsonb_build_object('kind', CASE WHEN v_ask THEN 'QUESTION' ELSE 'MESSAGE' END));
  RETURN jsonb_build_object('message_id', v_id);
END
$fn$;
-- the question that is answered; a question of another company does not exist here
CREATE FUNCTION public.tfai_message_question(p_company uuid, p jsonb) RETURNS public.tfai_message LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE q public.tfai_message;
BEGIN
  SELECT * INTO q FROM public.tfai_message m WHERE m.company_id = p_company AND m.id = CASE WHEN p ->> 'message_id' ~ '^[1-9][0-9]{0,17}$' THEN (p ->> 'message_id')::bigint END AND m.kind = 'QUESTION' FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "message_id"}'); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_message a WHERE a.company_id = p_company AND a.answer_to = q.id AND a.state = 'SENT') THEN PERFORM public.tfai_refuse('E-MESSAGE-ANSWERED', '{"field": "message_id"}'); END IF;
  RETURN q;
END
$fn$;
CREATE FUNCTION public.tfai_message_draft_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  q public.tfai_message;
  v_body text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_message_side(p_company, p_user) IS DISTINCT FROM 'CPA' THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  q := public.tfai_message_question(p_company, p);
  v_body := public.tfai_note_text(p, 'body', 4000);
  INSERT INTO public.tfai_message AS m (company_id, from_id, side, kind, answer_to, state, body, made_at) VALUES (p_company, p_user, 'CPA', 'ANSWER', q.id, 'DRAFT', v_body, public.tfai_clock())
  ON CONFLICT (company_id, answer_to) WHERE answer_to IS NOT NULL DO UPDATE SET body = excluded.body, from_id = excluded.from_id, made_at = excluded.made_at;
  PERFORM public.tfai_audit(p_company, p_user, 'ANSWER_DRAFTED', 'message:' || q.id, '{}'::jsonb);
  RETURN jsonb_build_object('message_id', q.id, 'state', 'DRAFT');
END
$fn$;
CREATE FUNCTION public.tfai_message_approve_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  q public.tfai_message;
  v_body text;
  v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF public.tfai_message_side(p_company, p_user) IS DISTINCT FROM 'CPA' THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  q := public.tfai_message_question(p_company, p);
  v_body := public.tfai_note_text(p, 'body', 4000);
  INSERT INTO public.tfai_message AS m (company_id, from_id, side, kind, answer_to, state, body, approved_by_id, made_at) VALUES (p_company, p_user, 'CPA', 'ANSWER', q.id, 'SENT', v_body, p_user, v_now)
  ON CONFLICT (company_id, answer_to) WHERE answer_to IS NOT NULL DO UPDATE SET body = excluded.body, state = 'SENT', from_id = excluded.from_id, approved_by_id = excluded.approved_by_id, made_at = excluded.made_at;
  PERFORM public.tfai_audit(p_company, p_user, 'ANSWER_APPROVED', 'message:' || q.id, '{}'::jsonb);
  RETURN jsonb_build_object('message_id', q.id, 'state', 'SENT');
END
$fn$;
CREATE FUNCTION public.tfai_message_seen_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF public.tfai_message_side(p_company, p_user) IS NULL THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_message_seen AS s (company_id, user_id, seen_at) VALUES (p_company, p_user, v_now) ON CONFLICT (company_id, user_id) DO UPDATE SET seen_at = greatest(s.seen_at, excluded.seen_at);
  RETURN '{"unread": 0}'::jsonb;
END
$fn$;

-- leaving with every file (R-231) -------------------------------------------------------------------------------------------------------------------
-- what this person may take along: the holder everything, the user of a CPA the originals and the results that were given free
CREATE FUNCTION public.tfai_leave_files(p_company uuid, p_user bigint) RETURNS SETOF public.tfai_store_file LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT f.* FROM public.tfai_store_file f WHERE f.company_id = p_company AND f.state = 'READY'
     AND (f.role <> 'RESULT' OR public.tfai_holder(p_company) = p_user OR EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = p_company AND r.output_id::text = f.origin))
$fn$;
CREATE FUNCTION public.tfai_leave_may(p_company uuid, p_user bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_is_store(p_company) AND (coalesce(public.tfai_holder(p_company) = p_user, false)
     OR EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.company_id = p_company AND k.user_id = p_user))
$fn$;
CREATE FUNCTION public.tfai_leave_get_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  l public.tfai_leave;
  v_newer integer;
  v_client boolean := public.tfai_is_client(p_user);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_leave_may(p_company, p_user) THEN RETURN jsonb_build_object('may', false); END IF;
  SELECT * INTO l FROM public.tfai_leave x WHERE x.company_id = p_company AND x.user_id = p_user ORDER BY x.started_at DESC, x.id LIMIT 1;
  SELECT count(*) INTO v_newer FROM public.tfai_leave_files(p_company, p_user) f WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(l.items) i WHERE i ->> 'id' = f.id);
  RETURN jsonb_strip_nulls(jsonb_build_object('may', true, 'client', v_client, 'files', (SELECT jsonb_build_object('count', count(*), 'bytes', coalesce(sum(f.size_bytes), 0)) FROM public.tfai_leave_files(p_company, p_user) f),
    'leave', CASE WHEN l.id IS NOT NULL THEN jsonb_build_object('leave_id', l.id, 'started_at', l.started_at, 'done', to_jsonb(l.done), 'missing', l.missing, 'newer', v_newer, 'confirmed_at', l.confirmed_at,
      'parts', (SELECT jsonb_agg(jsonb_build_object('part', g.n, 'files', q.files, 'bytes', q.bytes, 'done', g.n = ANY (l.done)) ORDER BY g.n) FROM generate_series(1, l.parts) g (n)
                  CROSS JOIN LATERAL (SELECT count(*) AS files, coalesce(sum((i ->> 'size')::bigint), 0) AS bytes FROM jsonb_array_elements(l.items) i WHERE (i ->> 'part')::int = g.n) q),
      'may_confirm', v_client AND l.confirmed_at IS NULL AND v_newer = 0 AND cardinality(l.done) = l.parts AND l.started_at > public.tfai_clock() - interval '7 days') END));
END
$fn$;
CREATE FUNCTION public.tfai_leave_begin_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f record;
  v_part integer := 1;
  v_n integer := 0;
  v_bytes bigint := 0;
  v_items jsonb[] := '{}';
  v_id uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_leave_may(p_company, p_user) THEN PERFORM public.tfai_refuse('E-LEAVE-NOT-HERE', '{}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-leave:' || p_company, 0));
  FOR f IN SELECT s.id, s.path, s.size_bytes, s.sha256, CASE WHEN s.n = 1 THEN s.name ELSE regexp_replace(s.name, '(\.[^.]*)?$', ' (' || s.n || ')\1') END AS name
             FROM (SELECT x.*, row_number() OVER (PARTITION BY x.path, lower(x.name) ORDER BY x.made_at, x.id) AS n FROM public.tfai_leave_files(p_company, p_user) x) s ORDER BY s.path, s.name, s.n LOOP
    -- a part is an archive that a browser and the server can handle: at most 40 files or 300 MB
    IF v_n > 0 AND (v_n >= 40 OR v_bytes + f.size_bytes > 314572800) THEN v_part := v_part + 1; v_n := 0; v_bytes := 0; END IF;
    v_n := v_n + 1;
    v_bytes := v_bytes + f.size_bytes;
    v_items := array_append(v_items, jsonb_build_object('part', v_part, 'id', f.id, 'name', f.path || '/' || f.name, 'size', f.size_bytes, 'sha256', f.sha256));
  END LOOP;
  INSERT INTO public.tfai_leave (company_id, user_id, started_at, parts, items) VALUES (p_company, p_user, public.tfai_clock(), v_part, to_jsonb(v_items)) RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'LEAVE_STARTED', 'leave:' || v_id, jsonb_build_object('files', cardinality(v_items), 'parts', v_part));
  RETURN public.tfai_leave_get_do(p_company, p_user);
END
$fn$;
-- the user of a CPA leaves: the access ends with this press. The web session itself is closed by the server right after it, because a call may not end the session it runs in
CREATE FUNCTION public.tfai_leave_confirm_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  l public.tfai_leave;
  v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_is_client(p_user) OR NOT public.tfai_leave_may(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));
  SELECT * INTO l FROM public.tfai_leave x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'leave_id') AND x.user_id = p_user FOR UPDATE;
  IF NOT FOUND OR l.confirmed_at IS NOT NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "leave_id"}'); END IF;
  IF cardinality(l.done) < l.parts THEN PERFORM public.tfai_refuse('E-LEAVE-PARTS', '{"field": "leave_id"}'); END IF;
  IF l.started_at <= v_now - interval '7 days' OR EXISTS (SELECT 1 FROM public.tfai_leave_files(p_company, p_user) f WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(l.items) i WHERE i ->> 'id' = f.id)) THEN
    PERFORM public.tfai_refuse('E-LEAVE-NEW', '{"field": "leave_id"}');
  END IF;
  UPDATE public.tfai_leave SET confirmed_at = v_now WHERE company_id = p_company AND id = l.id;
  UPDATE public.tfai_client SET state = 'DISABLED', updated_at = v_now WHERE company_id = p_company AND user_id = p_user;
  UPDATE public.tfai_membership SET status = 'REVOKED', revoked_at = clock_timestamp(), revoked_by_id = p_user WHERE company_id = p_company AND user_id = p_user AND status = 'ACTIVE';
  PERFORM public.tfai_audit(p_company, p_user, 'CLIENT_LEFT', 'leave:' || l.id, jsonb_build_object('files', jsonb_array_length(l.items), 'missing', jsonb_array_length(l.missing)));
  RETURN jsonb_build_object('left', true);
END
$fn$;
-- the records that a person can read without this program: they stand as tables in the first archive
CREATE FUNCTION public.tfai_leave_records(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_array(
    jsonb_build_object('name', 'Bank and card lines.csv', 'columns', '["Date", "Account", "Description", "In or out", "Amount", "Currency", "Confirmed"]'::jsonb, 'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(l.posted_on, a.display_name, l.description,
        CASE WHEN l.effect = 'INCREASE' THEN 'In' ELSE 'Out' END, round(l.amount_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, l.currency,
        CASE WHEN EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = l.id) THEN 'Yes' ELSE 'No' END) ORDER BY l.posted_on, a.display_name, l.line_no, l.id), '[]'::jsonb)
      FROM public.tfai_txn_line l JOIN public.tfai_account a ON a.company_id = p_company AND a.id = l.account_id JOIN public.tfai_currency c ON c.code = l.currency WHERE l.company_id = p_company)),
    jsonb_build_object('name', 'Invoices received.csv', 'columns', '["Date", "Supplier", "Number", "Subtotal", "Tax", "Total", "Currency"]'::jsonb, 'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(d.issue_date, d.supplier, coalesce(d.document_number, ''),
        coalesce(round(d.subtotal_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, ''), coalesce(round(d.tax_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, ''),
        round(d.total_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, d.currency) ORDER BY d.issue_date, d.seq), '[]'::jsonb)
      FROM public.tfai_supplier_document d JOIN public.tfai_currency c ON c.code = d.currency WHERE d.company_id = p_company)),
    jsonb_build_object('name', 'Invoices issued.csv', 'columns', '["Date", "Customer", "Number", "Subtotal", "Tax", "Total", "Currency"]'::jsonb, 'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(d.issue_date, d.customer, d.document_number,
        coalesce(round(d.subtotal_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, ''), coalesce(round(d.tax_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, ''),
        round(d.total_minor::numeric / power(10::numeric, c.exponent), c.exponent)::text, d.currency) ORDER BY d.issue_date, d.seq), '[]'::jsonb)
      FROM public.tfai_customer_invoice d JOIN public.tfai_currency c ON c.code = d.currency WHERE d.company_id = p_company)),
    jsonb_build_object('name', 'Timesheets.csv', 'columns', '["Employee", "From", "To", "Total", "State"]'::jsonb, 'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(e.code, t.from_date, t.to_date, t.days_total::text, t.state) ORDER BY t.from_date, e.code, t.id), '[]'::jsonb)
      FROM public.tfai_timesheet_paper t JOIN public.tfai_employee e ON e.company_id = p_company AND e.id = t.employee_id WHERE t.company_id = p_company)),
    jsonb_build_object('name', 'Messages.csv', 'columns', '["Time (UTC)", "From", "Kind", "Text"]'::jsonb, 'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(to_char(m.made_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI'), coalesce(public.tfai_person_name(m.from_id), 'User'), m.kind, m.body)
        ORDER BY m.made_at, m.id), '[]'::jsonb) FROM public.tfai_message m WHERE m.company_id = p_company AND m.state = 'SENT')))
$fn$;
-- the two steps of the server: the files of one part, and what became of it
CREATE FUNCTION public.tfai_leave_step(p_step text, p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  l public.tfai_leave;
  v_part integer := CASE WHEN public.tfai_intake_int(p -> 'part', 1, 100000) THEN (p ->> 'part')::integer END;
BEGIN
  SELECT * INTO l FROM public.tfai_leave x WHERE x.company_id = public.tfai_uuid(p ->> 'company_id') AND x.id = public.tfai_uuid(p ->> 'leave_id') AND x.confirmed_at IS NULL FOR UPDATE;
  IF l.id IS NULL OR v_part IS NULL OR v_part > l.parts THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
  IF p_step = 'LEAVE' THEN
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('parts', l.parts, 'company', (SELECT c.legal_name FROM public.tfai_company c WHERE c.id = l.company_id),
      'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', i ->> 'name', 'size', f.size_bytes, 'sha256', f.sha256, 'drive_id', f.drive_id) ORDER BY i ->> 'name'), '[]'::jsonb)
                  FROM jsonb_array_elements(l.items) i JOIN public.tfai_store_file f ON f.company_id = l.company_id AND f.id = i ->> 'id' WHERE (i ->> 'part')::int = v_part),
      'list', CASE WHEN v_part = 1 THEN (SELECT coalesce(jsonb_agg(i - 'id' ORDER BY (i ->> 'part')::int, i ->> 'name'), '[]'::jsonb) FROM jsonb_array_elements(l.items) i) END,
      'records', CASE WHEN v_part = 1 THEN public.tfai_leave_records(l.company_id) END));
  END IF;
  IF jsonb_typeof(p -> 'missing') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'missing') > 40 THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
  UPDATE public.tfai_leave SET done = (SELECT coalesce(array_agg(DISTINCT q.n ORDER BY q.n), '{}') FROM unnest(l.done || v_part) q (n)),
         missing = (SELECT coalesce(jsonb_agg(DISTINCT z.v), '[]'::jsonb) FROM (SELECT v FROM jsonb_array_elements(l.missing) v WHERE v ->> 'part' IS DISTINCT FROM v_part::text
           UNION ALL SELECT jsonb_build_object('part', v_part, 'name', i ->> 'name') FROM jsonb_array_elements(l.items) i WHERE (i ->> 'part')::int = v_part AND p -> 'missing' ? (i ->> 'id')) z (v))
   WHERE company_id = l.company_id AND id = l.id;
  RETURN '{"ok": true}'::jsonb;
END
$fn$;

-- another CPA (R-168, R-185): the user asks, the new CPA accepts ------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_cpa_change_offer(p_company uuid, p_to integer, p_asked integer) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid;
BEGIN
  INSERT INTO public.tfai_holder_offer (company_id, user_id, offered_by_id, offered_at, asked_by_id) VALUES (p_company, p_to, public.tfai_holder(p_company), public.tfai_clock(), p_asked) RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_asked, 'CPA_CHANGE_ASKED', 'holder_offer:' || v_id, jsonb_build_object('name', public.tfai_person_name(p_to)));
  RETURN v_id;
END
$fn$;
CREATE FUNCTION public.tfai_cpa_change_get_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN jsonb_strip_nulls(jsonb_build_object('may', public.tfai_is_client(p_user) AND public.tfai_edition() = 'PLATFORM', 'cpa', public.tfai_person_name(public.tfai_holder(p_company)),
    'offer', (SELECT jsonb_build_object('offer_id', o.id, 'name', public.tfai_person_name(o.user_id), 'asked_at', o.offered_at, 'asked', o.asked_by_id IS NOT NULL) FROM public.tfai_holder_offer o WHERE o.company_id = p_company AND o.state = 'OPEN'),
    'wanted', (SELECT jsonb_build_object('name', w.name, 'gmail', CASE WHEN w.asked_by_id = p_user THEN w.gmail END, 'asked_at', w.asked_at) FROM public.tfai_cpa_wanted w WHERE w.company_id = p_company AND w.state = 'WAITING'),
    'former', (SELECT jsonb_agg(jsonb_build_object('name', public.tfai_person_name(h.user_id), 'until', h.valid_until) ORDER BY h.valid_until) FROM public.tfai_company_holder h WHERE h.company_id = p_company AND h.valid_until IS NOT NULL)));
END
$fn$;
CREATE FUNCTION public.tfai_cpa_change_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_gmail text := lower(btrim(coalesce(p ->> 'gmail', '')));
  v_key text := public.tfai_gmail_key(v_gmail);
  v_to integer;
  v_name text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_is_client(p_user) OR public.tfai_edition() <> 'PLATFORM' THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF v_key IS NULL OR length(v_gmail) > 120 THEN PERFORM public.tfai_refuse('E-CLIENT-GMAIL', '{"field": "gmail"}'); END IF;
  v_name := public.tfai_note_text(p, 'name', 120);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));
  PERFORM 1 FROM public.tfai_company c WHERE c.id = p_company FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.tfai_holder_offer o WHERE o.company_id = p_company AND o.state = 'OPEN') OR EXISTS (SELECT 1 FROM public.tfai_cpa_wanted w WHERE w.company_id = p_company AND w.state = 'WAITING') THEN
    PERFORM public.tfai_refuse('E-HOLDER-OFFER-OPEN', '{"field": "gmail"}');
  END IF;
  SELECT a.user_id INTO v_to FROM public.tfai_cpa_account a WHERE a.gmail_key = v_key;
  IF v_to IS NOT NULL AND v_to = public.tfai_holder(p_company) THEN PERFORM public.tfai_refuse('E-HOLDER-PERSON', '{"field": "gmail"}'); END IF;
  IF v_to IS NOT NULL AND public.tfai_may_hold('CPA', v_to) THEN
    PERFORM public.tfai_cpa_change_offer(p_company, v_to, p_user::integer);
  ELSE  -- the answer is the same whether the address is unknown or belongs to somebody who is no CPA: the administrator decides whom to admit
    INSERT INTO public.tfai_cpa_wanted AS w (company_id, name, gmail, gmail_key, asked_by_id, asked_at) VALUES (p_company, v_name, v_gmail, v_key, p_user, public.tfai_clock())
    ON CONFLICT (company_id) DO UPDATE SET name = excluded.name, gmail = excluded.gmail, gmail_key = excluded.gmail_key, asked_by_id = excluded.asked_by_id, asked_at = excluded.asked_at, state = 'WAITING';
    PERFORM public.tfai_audit(p_company, p_user, 'CPA_CHANGE_ASKED', 'client:' || p_company, jsonb_build_object('name', v_name, 'state', 'WAITING'));
  END IF;
  RETURN public.tfai_cpa_change_get_do(p_company, p_user);
END
$fn$;
CREATE FUNCTION public.tfai_cpa_change_end_do(p_company uuid, p_user bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_n integer := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_is_client(p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));
  PERFORM 1 FROM public.tfai_company c WHERE c.id = p_company FOR UPDATE;
  UPDATE public.tfai_holder_offer SET state = 'WITHDRAWN', closed_at = public.tfai_clock() WHERE company_id = p_company AND state = 'OPEN' AND asked_by_id IS NOT NULL;
  IF FOUND THEN v_n := 1; END IF;
  UPDATE public.tfai_cpa_wanted SET state = 'WITHDRAWN' WHERE company_id = p_company AND state = 'WAITING';
  IF NOT FOUND AND v_n = 0 THEN PERFORM public.tfai_refuse('E-HOLDER-OFFER-CLOSED', '{}'); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_CHANGE_ENDED', 'client:' || p_company, '{}'::jsonb);
  RETURN public.tfai_cpa_change_get_do(p_company, p_user);
END
$fn$;
-- missing papers (R-143) ---------------------------------------------------------------------------------------------------------------------------
-- what is missing in the years that are still open: the statements of months that are over, and the confirmed costs on a statement to which no invoice or
-- receipt fits. A cost for which nobody writes an invoice (a fee of the bank, interest, wages, a tax) is left out
CREATE FUNCTION public.tfai_paper_missing(p_company uuid) RETURNS TABLE (ref text, title text, detail text, day date) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_last date := date_trunc('month', public.tfai_today())::date - 1;
  v_years daterange[];
  v_from date;
  v_docs jsonb;
  v_lines jsonb;
  v_ans jsonb;
  v_met jsonb;
BEGIN
  RETURN QUERY SELECT 'STATEMENT:' || (z.x ->> 'account_id') || ':' || (z.x ->> 'slot_start'), 'Statement missing: ' || a.display_name || ', ' || (z.x ->> 'slot_start') || ' to ' || (z.x ->> 'slot_end'), NULL::text, (z.x ->> 'slot_end')::date
    FROM public.tfai_fiscal_period f CROSS JOIN LATERAL jsonb_array_elements(public.tfai_expected_slots(p_company, f.id)) z (x)
    JOIN public.tfai_account a ON a.company_id = p_company AND a.id::text = z.x ->> 'account_id'
   WHERE f.company_id = p_company AND f.status NOT IN ('WITHDRAWN', 'FINALIZED') AND f.start_date <= v_last AND public.tfai_year_locked(p_company, f.end_date) IS NULL
     AND z.x ->> 'kind' = 'STATEMENT' AND z.x ->> 'state' = 'MISSING' AND (z.x ->> 'slot_end')::date <= v_last;
  SELECT array_agg(daterange(f.start_date, f.end_date, '[]')), min(f.start_date) INTO v_years, v_from FROM public.tfai_fiscal_period f
   WHERE f.company_id = p_company AND f.status NOT IN ('WITHDRAWN', 'FINALIZED') AND f.start_date <= v_last AND public.tfai_year_locked(p_company, f.end_date) IS NULL;
  IF v_from IS NULL THEN RETURN; END IF;
  SELECT coalesce(jsonb_agg(q), '[]'::jsonb) INTO v_docs FROM public.tfai_invoice_documents(p_company, 'EXPENSE', v_from - 180, v_last + 90) q;
  SELECT coalesce(jsonb_agg(q), '[]'::jsonb) INTO v_lines FROM public.tfai_invoice_lines(p_company, 'EXPENSE', v_from - 185, v_last) q;
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.subject, q.question, q.target), '[]'::jsonb) INTO v_ans FROM public.tfai_invoice_answers(p_company, 'EXPENSE') q;
  v_met := public.tfai_invoice_match_bank('EXPENSE', v_docs, v_lines, v_ans);
  RETURN QUERY SELECT 'LINE:' || r.line_id, 'Invoice or receipt missing: ' || r.posted_on || ', ' || to_char(r.out_minor / 100.0, 'FM999999999990.00') || ' ' || r.currency, left(concat_ws(', ', r.description, a.display_name), 1000), r.posted_on
    FROM public.tfai_line_confirm_rows(p_company, v_from, v_last, NULL, NULL) r JOIN public.tfai_account a ON a.company_id = p_company AND a.id = r.account_id
   WHERE r.confirmation_id IS NOT NULL AND r.out_minor > 0 AND r.class IN ('OPERATING_EXPENSE', 'CAPITAL_EXPENDITURE') AND r.posted_on <@ ANY (v_years)
     AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_lines) l WHERE l ->> 'id' = r.line_id::text)
     AND NOT EXISTS (SELECT 1 FROM jsonb_each(v_met) m WHERE m.value -> 'lines' ? r.line_id::text)
     AND r.description !~* '(\m(bank|account|service|monthly|plan|overdraft|transaction|transfer|wire|nsf|annual|card)\M.{0,20}\m(charges?|fees?)\M|\minterest\M|payroll|\mwages?\M|salar|\mcpp\M|\mei\M|\mwsib\M|receiver general|\mcra\M|\mgst\M|\mhst\M|income tax|penalt)'
   ORDER BY r.posted_on, r.line_id LIMIT 40;
END
$fn$;
-- once a day: a paper that is missing becomes a request to the user of the company, is asked for again after the days the CPA set, and ends when it is there.
-- What the CPA closed is not asked for again; what the user answered waits for the CPA. While papers of the user are on their way to the review nobody is reminded
CREATE FUNCTION public.tfai_paper_ask() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k record;
  m record;
  v_refs text[];
  v_again boolean;
BEGIN
  FOR k IN SELECT c.company_id, coalesce(c.ask_days, CASE WHEN public.tfai_is_store(c.company_id) THEN 7 ELSE 0 END) AS days FROM public.tfai_client c JOIN public.tfai_company o ON o.id = c.company_id AND o.workspace_state = 'ACTIVE' AND o.archived_at IS NULL
            WHERE c.state = 'ACTIVE' AND c.gmail IS NOT NULL AND public.tfai_company_write_block(c.company_id) IS NULL ORDER BY c.company_id LOOP
    CONTINUE WHEN k.days = 0 AND NOT EXISTS (SELECT 1 FROM public.tfai_client_todo t WHERE t.company_id = k.company_id AND t.kind = 'PAPER' AND t.state <> 'CLOSED');
    BEGIN
      v_refs := '{}';
      IF k.days > 0 THEN
        FOR m IN SELECT * FROM public.tfai_paper_missing(k.company_id) q ORDER BY q.day, q.ref LOOP
          v_refs := v_refs || m.ref;
          CONTINUE WHEN EXISTS (SELECT 1 FROM public.tfai_client_todo t WHERE t.company_id = k.company_id AND t.kind = 'PAPER' AND t.ref = m.ref AND (t.state <> 'CLOSED' OR t.closed_by_id IS NOT NULL));
          PERFORM public.tfai_client_todo_put(k.company_id, NULL, 'PAPER', m.ref, m.title, m.detail);
        END LOOP;
      END IF;
      UPDATE public.tfai_client_todo t SET state = 'CLOSED', later_on = NULL, closed_at = public.tfai_clock() WHERE t.company_id = k.company_id AND t.kind = 'PAPER' AND t.state <> 'CLOSED' AND t.ref <> ALL (v_refs);
      UPDATE public.tfai_client_todo t SET asked_at = public.tfai_clock() WHERE t.company_id = k.company_id AND t.kind = 'PAPER' AND t.state = 'OPEN'
         AND greatest(t.asked_at, (SELECT max(u.closed_at) FROM public.tfai_upload u WHERE u.company_id = k.company_id AND u.state = 'RECEIVED')) < public.tfai_clock() - make_interval(days => k.days) + interval '1 hour';
      v_again := FOUND;
      IF v_again THEN PERFORM public.tfai_client_mail_queue(k.company_id); END IF;
      PERFORM public.tfai_log_fault_over(k.company_id, 'papers');
    EXCEPTION WHEN OTHERS THEN  -- one company does not stop the others
      PERFORM public.tfai_log_put(k.company_id, 'FAULT', 'E-PAPER-ASK', 'SYSTEM', false, 'The daily run could not look for missing papers of this company (' || SQLSTATE || ').', 'papers', NULL, NULL);
    END;
  END LOOP;
END
$fn$;
-- a CPA whom users asked for has joined: each of these companies is offered to them now
CREATE FUNCTION public.tfai_cpa_wanted_joined(p_cpa integer) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE w public.tfai_cpa_wanted;
BEGIN
  FOR w IN SELECT x.* FROM public.tfai_cpa_wanted x JOIN public.tfai_cpa_account a ON a.user_id = p_cpa AND a.gmail_key = x.gmail_key JOIN public.tfai_company c ON c.id = x.company_id AND c.workspace_state = 'ACTIVE' AND c.archived_at IS NULL
            WHERE x.state = 'WAITING' ORDER BY x.company_id LOOP
    PERFORM 1 FROM public.tfai_company c WHERE c.id = w.company_id FOR UPDATE;
    CONTINUE WHEN public.tfai_company_write_block(w.company_id) IS NOT NULL OR public.tfai_holder(w.company_id) = p_cpa OR EXISTS (SELECT 1 FROM public.tfai_holder_offer o WHERE o.company_id = w.company_id AND o.state = 'OPEN');
    UPDATE public.tfai_cpa_wanted SET state = 'JOINED' WHERE company_id = w.company_id;
    PERFORM public.tfai_cpa_change_offer(w.company_id, p_cpa, w.asked_by_id);
  END LOOP;
END
$fn$;

-- step 3 let the administrator read a company of a CPA with an open permission; a page of the web app now finds that company too. It is not in the
-- administrator's own list, and every read of the page is listed for the CPA as before.
CREATE FUNCTION public.tfai_page_opened(p_company text, p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid := public.tfai_uuid(p_company);
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  IF v_id IS NULL OR public.tfai_platform_open(v_id, p_user) IS DISTINCT FROM true THEN RETURN NULL; END IF;
  RETURN (SELECT jsonb_strip_nulls(jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'workspace_state', c.workspace_state, 'role', 'ADMIN', 'archived', false, 'kind', c.kind, 'holder', false,
                   'store', public.tfai_store_state(c.id), 'until', (SELECT max(a.ends_at) FROM public.tfai_platform_access a WHERE a.company_id = c.id AND a.ended_at IS NULL)))
            FROM public.tfai_company c WHERE c.id = v_id);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
