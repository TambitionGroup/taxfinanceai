-- Invoices that arrive by e-mail (Owner order of 2026-12-25, 10:32Z). The agent reads the Gmail account of the Owner, read-only, and there only the
-- messages with the label @Corp/Invoice/<code of the company> (OD-024, AD-04). It saves the attachments of a message, or the message itself as a PDF, in
-- the folder for expense invoices of the company's Inbox. There they wait for the CPA like every other file. This file: what was read, and the agent's steps.
CREATE TABLE public.tfai_mail_message (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  message_id text NOT NULL CHECK (message_id ~ '^[A-Za-z0-9_-]{1,64}$'),            -- the id Gmail gives: a message is saved once, also when its files are gone
  state text NOT NULL DEFAULT 'NEW' CHECK (state IN ('NEW', 'SAVED', 'FAILED', 'MOVED')),   -- MOVED: the label was taken off before it was read
  received_at timestamptz,
  sender text CHECK (length(sender) <= 200),
  subject text CHECK (length(subject) <= 200),
  file_ids text[] NOT NULL DEFAULT '{}',
  skipped integer NOT NULL DEFAULT 0 CHECK (skipped >= 0),                          -- attachments that are not accepted: their type or size
  tries integer NOT NULL DEFAULT 0 CHECK (tries >= 0),
  tried_at timestamptz,
  code text CHECK (code ~ '^E-[A-Z0-9-]{1,60}$'),
  found_at timestamptz NOT NULL,
  saved_at timestamptz,
  PRIMARY KEY (company_id, message_id),
  CHECK ((state = 'SAVED') = (saved_at IS NOT NULL)),
  CHECK (state <> 'SAVED' OR cardinality(file_ids) > 0)
);
CREATE INDEX tfai_mail_message_files ON public.tfai_mail_message USING gin (file_ids);
-- the last look into the mailbox for a company
CREATE TABLE public.tfai_mail_box (
  company_id uuid PRIMARY KEY REFERENCES public.tfai_company (id),
  looked_at timestamptz NOT NULL,
  code text CHECK (code ~ '^E-[A-Z0-9-]{1,60}$')
);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_mail_message', 'tfai_mail_box'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
    INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES (t, 'BUSINESS_HISTORY', NULL);
  END LOOP;
END
$rls$;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- NULL: a company without a code, one whose code another company has too (nobody can say whose mail it is), or one whose names are not kept (test data): its mail is not read
CREATE FUNCTION public.tfai_mail_label(p_company uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE WHEN NOT public.tfai_intake_gated(p_company)
  AND NOT EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id <> p_company AND public.tfai_company_code(c.id) = public.tfai_company_code(p_company)) THEN '@Corp/Invoice/' || public.tfai_company_code(p_company) END $fn$;

-- where the files go: the folder for expense invoices the Inbox has already, by year; for another year a folder of the same name
CREATE FUNCTION public.tfai_mail_folders(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT x.path, h.h ->> 'year' AS year FROM public.tfai_inbox_folder x CROSS JOIN LATERAL (SELECT public.tfai_folder_hint(x.path) AS h) h
              WHERE x.company_id = p_company AND x.gone_at IS NULL AND h.h ->> 'kind' = 'INVOICE_EXPENSE' AND x.path ~ '^(19|20)[0-9]{2}/[^/]+$')
  SELECT jsonb_build_object('years', (SELECT coalesce(jsonb_object_agg(q.year, q.path), '{}'::jsonb) FROM (SELECT d.year, min(d.path) AS path FROM d GROUP BY d.year) q),
                            'name', coalesce((SELECT split_part(d.path, '/', 2) FROM d ORDER BY d.year DESC, d.path LIMIT 1), 'invoice-expense'))
$fn$;

CREATE FUNCTION public.tfai_mail_args_ok(b jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(CASE b ->> 'step'
    WHEN 'START' THEN NOT b ?| '{ids,code,message}'
    WHEN 'NEXT' THEN NOT b ?| '{ids,code,message}'
    WHEN 'FOUND' THEN NOT b ? 'message' AND jsonb_typeof(b -> 'ids') = 'array' AND jsonb_array_length(b -> 'ids') <= 500
      AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'ids') x WHERE coalesce(x #>> '{}', '') !~ '^[A-Za-z0-9_-]{1,64}$') AND (NOT b ? 'code' OR coalesce(b ->> 'code', '') ~ '^E-[A-Z0-9-]{1,60}$')
    WHEN 'DONE' THEN NOT b ?| '{ids,code}' AND jsonb_typeof(b -> 'message') = 'object' AND coalesce(b #>> '{message,id}', '') ~ '^[A-Za-z0-9_-]{1,64}$'
      AND (CASE WHEN b -> 'message' ? 'code' THEN NOT b -> 'message' ? 'received_at' ELSE false END  -- it could not be opened
           OR (coalesce(b #>> '{message,received_at}', '') ~ '^(19|20)[0-9]{2}-(0[1-9]|1[0-2])-([0-2][0-9]|3[01])T[0-9:.]{8,12}Z$' AND jsonb_typeof(b #> '{message,sender}') = 'string' AND jsonb_typeof(b #> '{message,subject}') = 'string'))
      AND CASE WHEN b -> 'message' ? 'code' THEN coalesce(b #>> '{message,code}', '') ~ '^E-[A-Z0-9-]{1,60}$'
          ELSE public.tfai_intake_int(b #> '{message,skipped}', 0, 500) AND jsonb_typeof(b #> '{message,files}') = 'array' AND jsonb_array_length(b #> '{message,files}') BETWEEN 1 AND 100
           AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b #> '{message,files}') x WHERE coalesce(x #>> '{}', '') !~ '^[A-Za-z0-9_-]{1,200}$') END END, false)
$fn$;

-- a fault of the mailbox itself, not of one message: nothing can be saved for the company until it is over
CREATE FUNCTION public.tfai_mail_box_put(p_company uuid, p_code text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  INSERT INTO public.tfai_mail_box (company_id, looked_at, code) VALUES (p_company, public.tfai_clock(), p_code)
  ON CONFLICT (company_id) DO UPDATE SET looked_at = excluded.looked_at, code = excluded.code;
  IF p_code IS NULL OR p_code = 'E-MAIL-LABEL' THEN PERFORM public.tfai_log_fault_over(p_company, 'mail:box');  -- without the label nobody uses it for this company
  ELSE PERFORM public.tfai_log_put(p_company, 'FAULT', p_code, 'SYSTEM', false, 'The invoices that arrive by e-mail were not read or not saved.', 'mail:box', NULL, NULL); END IF;
END
$fn$;

-- the steps of the agent within one request to read the Inbox: START (the label), FOUND (what carries it), NEXT (five to save), DONE (one is saved)
CREATE FUNCTION public.tfai_agent_mail(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  v_step text := b ->> 'step';
  v_now timestamptz := public.tfai_clock();
  v_label text;
  x jsonb := b -> 'message';
  v_code text := b #>> '{message,code}';
  m public.tfai_mail_message;
  v jsonb;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  PERFORM public.tfai_intake_open_request(v_cid, b ->> 'request_id');
  v_label := public.tfai_mail_label(v_cid);
  IF v_step = 'START' THEN
    RETURN jsonb_build_object('label', CASE WHEN NOT public.tfai_client_inbox_held(v_cid) THEN v_label END, 'account', (SELECT u.username FROM public.auth_user u WHERE u.id = public.tfai_intake_owner(v_cid)), 'folders', public.tfai_mail_folders(v_cid));
  END IF;
  IF v_label IS NULL THEN RAISE EXCEPTION 'E-MAIL-LABEL' USING ERRCODE = 'TFA01'; END IF;
  IF v_step = 'FOUND' THEN
    PERFORM public.tfai_mail_box_put(v_cid, b ->> 'code');
    INSERT INTO public.tfai_mail_message AS t (company_id, message_id, found_at) SELECT DISTINCT v_cid, i, v_now FROM jsonb_array_elements_text(b -> 'ids') i
    ON CONFLICT (company_id, message_id) DO UPDATE SET state = 'NEW', tries = 0, tried_at = NULL, code = NULL WHERE t.state = 'MOVED';
  ELSIF v_step = 'NEXT' THEN
    WITH q AS (SELECT t.message_id FROM public.tfai_mail_message t WHERE t.company_id = v_cid AND NOT public.tfai_client_inbox_held(v_cid) AND t.state = 'NEW' AND t.tries < 3 AND coalesce(t.tried_at, '-infinity') <= v_now - interval '10 minutes'
                ORDER BY t.found_at, t.message_id LIMIT 5 FOR UPDATE),
    u AS (UPDATE public.tfai_mail_message t SET tries = t.tries + 1, tried_at = v_now FROM q WHERE t.company_id = v_cid AND t.message_id = q.message_id RETURNING t.message_id)
    SELECT coalesce(jsonb_agg(u.message_id ORDER BY u.message_id), '[]'::jsonb) INTO v FROM u;
    RETURN jsonb_build_object('messages', v);
  ELSE
    SELECT * INTO m FROM public.tfai_mail_message t WHERE t.company_id = v_cid AND t.message_id = x ->> 'id' FOR UPDATE;
    IF m.message_id IS NULL THEN RAISE EXCEPTION 'E-MAIL-UNKNOWN' USING ERRCODE = 'TFA01'; END IF;
    IF m.state = 'SAVED' THEN RETURN jsonb_build_object('state', m.state); END IF;  -- the answer was lost and came again
    IF x ? 'received_at' THEN
      UPDATE public.tfai_mail_message SET received_at = (x ->> 'received_at')::timestamptz, sender = left(public.tfai_clean_line(x ->> 'sender'), 200), subject = left(public.tfai_clean_line(x ->> 'subject'), 200)
       WHERE company_id = v_cid AND message_id = m.message_id;
    END IF;
    IF v_code IS NULL THEN
      UPDATE public.tfai_mail_message SET state = 'SAVED', saved_at = v_now, code = NULL, file_ids = ARRAY(SELECT jsonb_array_elements_text(x -> 'files')), skipped = (x ->> 'skipped')::int
       WHERE company_id = v_cid AND message_id = m.message_id RETURNING * INTO m;
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
      VALUES (v_cid, NULL, 'SYSTEM', 'MAIL_SAVED', 'mail:' || m.message_id, jsonb_build_object('agent_id', p_agent, 'files', cardinality(m.file_ids), 'skipped', m.skipped));
      PERFORM public.tfai_log_fault_over(v_cid, 'mail:' || m.message_id);
    ELSIF v_code = 'E-MAIL-FOLDER' THEN  -- the Inbox takes no file: the message itself is not at fault
      UPDATE public.tfai_mail_message SET tries = 0, code = v_code WHERE company_id = v_cid AND message_id = m.message_id RETURNING * INTO m;
      PERFORM public.tfai_mail_box_put(v_cid, v_code);
    ELSE
      UPDATE public.tfai_mail_message SET code = v_code, state = CASE WHEN v_code = 'E-MAIL-MOVED' THEN 'MOVED' WHEN tries >= 3 THEN 'FAILED' ELSE 'NEW' END
       WHERE company_id = v_cid AND message_id = m.message_id RETURNING * INTO m;
      IF m.state = 'FAILED' THEN PERFORM public.tfai_log_put(v_cid, 'FAULT', v_code, 'SYSTEM', false, 'An e-mail could not be read. Save its invoice in the Inbox by hand.', 'mail:' || m.message_id, NULL, NULL); END IF;
    END IF;
    RETURN jsonb_build_object('state', m.state);
  END IF;
  RETURN jsonb_build_object('open', (SELECT count(*) FROM public.tfai_mail_message t WHERE t.company_id = v_cid AND t.state = 'NEW' AND t.tries < 3 AND coalesce(t.tried_at, '-infinity') <= v_now - interval '10 minutes'));
END
$fn$;

-- one line of text that came from outside
CREATE FUNCTION public.tfai_clean_line(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT btrim(regexp_replace(coalesce(p, ''), '[[:cntrl:][:space:]]+', ' ', 'g')) $fn$;

-- for the Inbox page: the label, the last look, and the messages of 90 days of which something is missing in the Inbox (the last kind: a run ended on it three times)
CREATE FUNCTION public.tfai_mail_json(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('label', public.tfai_mail_label(p_company), 'looked_at', x.looked_at, 'code', x.code,
    'saved', (SELECT count(*) FROM public.tfai_mail_message m WHERE m.company_id = p_company AND m.state = 'SAVED'),
    'open', (SELECT coalesce(jsonb_agg(jsonb_build_object('saved', q.state = 'SAVED', 'sender', q.sender, 'subject', q.subject, 'received_at', q.received_at, 'found_at', q.found_at, 'skipped', q.skipped) ORDER BY q.found_at DESC, q.message_id), '[]'::jsonb)
               FROM (SELECT * FROM public.tfai_mail_message m WHERE m.company_id = p_company AND m.found_at > public.tfai_clock() - interval '90 days'
                        AND (m.state = 'FAILED' OR m.skipped > 0 OR (m.state = 'NEW' AND m.tries >= 3 AND m.tried_at < public.tfai_clock() - interval '10 minutes')) ORDER BY m.found_at DESC, m.message_id LIMIT 20) q)))
    FROM (SELECT 1) one LEFT JOIN public.tfai_mail_box x ON x.company_id = p_company
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
