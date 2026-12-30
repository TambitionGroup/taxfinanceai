-- Step 6 of the next version, the platform (TFAI-DEC-NEXT-006): the functions of the platform's Drive. The store takes the place of an agent of Google
-- Drive: it stands in the register of agents without a secret, its companies are bound to it, and the folders of a company have made-up numbers here
-- (pi_, pp_, pd_). So the checks, receipts and papers of an own company hold for a company of the platform without a second set of rules. Its receipts
-- keep the verifier kind APPS_SCRIPT and name the version platform-store/1. No page and no tool returns a number of Google Drive.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_is_store(p_company uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_store s WHERE s.company_id = p_company)
$fn$;
-- the Inbox folder that an uploaded paper was put into. The other companies have it from the runs of their agent; an upload has no run
CREATE FUNCTION public.tfai_store_source_folder(p_company uuid, p_source uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT nullif(f.folder, '') FROM public.tfai_source_record s JOIN public.tfai_inbox_file f ON f.company_id = s.company_id AND f.file_id = s.inbox_file_id
   WHERE s.company_id = p_company AND s.id = p_source AND public.tfai_is_store(p_company)
$fn$;
CREATE FUNCTION public.tfai_store_drive(p_purpose text) RETURNS public.tfai_platform_drive LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT d FROM public.tfai_platform_drive d WHERE d.purpose = p_purpose AND d.ended_at IS NULL
$fn$;
-- a company whose files belong into the platform's Drive: every company of a CPA, and an own company of anyone but the administrator
CREATE FUNCTION public.tfai_store_wanted(p_company uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_edition() = 'PLATFORM' AND EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = p_company AND c.workspace_state NOT IN ('ARCHIVED', 'DELETED')
     AND (c.kind = 'CPA' OR NOT coalesce(public.tfai_is_administrator(public.tfai_holder(c.id)), true)))
$fn$;
-- how the pages speak of the files of a company: NULL = its own Drive, WAITING = the platform's Drive is not connected yet, ENDED = the permission ended, READY
CREATE FUNCTION public.tfai_store_state(p_company uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN public.tfai_is_store(p_company) THEN CASE WHEN (public.tfai_store_drive('FILES')).id IS NULL THEN 'ENDED' ELSE 'READY' END
              WHEN public.tfai_store_wanted(p_company) AND NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding b WHERE b.company_id = p_company AND b.status = 'ACTIVE') THEN 'WAITING' END
$fn$;
CREATE FUNCTION public.tfai_store_agent() RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v uuid;
BEGIN
  SELECT a.id INTO v FROM public.tfai_agent a WHERE a.label = 'Platform store' AND a.status = 'ACTIVE' ORDER BY a.registered_at, a.id LIMIT 1;
  IF v IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-store-agent', 0));
    SELECT a.id INTO v FROM public.tfai_agent a WHERE a.label = 'Platform store' AND a.status = 'ACTIVE' ORDER BY a.registered_at, a.id LIMIT 1;
    IF v IS NULL THEN INSERT INTO public.tfai_agent (label, backup_authority) VALUES ('Platform store', false) RETURNING id INTO v; END IF;
  END IF;
  RETURN v;
END
$fn$;
-- the company, its binding and its two folders; again after a restore, which ends every binding. Whoever is bound to another agent keeps it.
CREATE FUNCTION public.tfai_store_open(p_company uuid) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_agent uuid := public.tfai_store_agent();
  v_bound uuid;
  v_key text;
  v_role text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-agent-binding:' || p_company, 0));
  SELECT b.agent_id INTO v_bound FROM public.tfai_agent_binding b WHERE b.company_id = p_company AND b.status = 'ACTIVE';
  IF v_bound IS NOT NULL AND v_bound <> v_agent THEN RETURN false; END IF;
  INSERT INTO public.tfai_store (company_id, key, opened_at) VALUES (p_company, replace(gen_random_uuid()::text, '-', ''), public.tfai_clock()) ON CONFLICT DO NOTHING;
  SELECT s.key INTO v_key FROM public.tfai_store s WHERE s.company_id = p_company;
  IF v_bound IS NULL THEN
    INSERT INTO public.tfai_agent_binding (company_id, agent_id, bound_by_id, bound_at) VALUES (p_company, v_agent, public.tfai_holder(p_company), public.tfai_clock());
  END IF;
  FOREACH v_role IN ARRAY '{INBOX,PROCESSED}'::text[] LOOP
    INSERT INTO public.tfai_drive_root (company_id, role, folder_id, root_version, chain, registered_by)
    SELECT p_company, v_role, CASE v_role WHEN 'INBOX' THEN 'pi_' ELSE 'pp_' END || v_key, coalesce((SELECT max(r.root_version) FROM public.tfai_drive_root r WHERE r.company_id = p_company AND r.role = v_role), 0) + 1,
           jsonb_build_array('ph_' || v_key, 'platform'), 'platform store'
     WHERE NOT EXISTS (SELECT 1 FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = v_role AND d.valid_to IS NULL);
  END LOOP;
  RETURN true;
END
$fn$;
CREATE FUNCTION public.tfai_store_open_all() RETURNS integer LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT count(*) FILTER (WHERE public.tfai_store_open(c.id))::int FROM public.tfai_company c WHERE public.tfai_store_wanted(c.id)
$fn$;
CREATE FUNCTION public.tfai_platform_settings() RETURNS public.tfai_platform_setting LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s public.tfai_platform_setting;
BEGIN
  SELECT * INTO s FROM public.tfai_platform_setting WHERE id = 1;
  IF s.id IS NULL THEN
    INSERT INTO public.tfai_platform_setting (id) VALUES (1) ON CONFLICT DO NOTHING;
    SELECT * INTO s FROM public.tfai_platform_setting WHERE id = 1;
  END IF;
  RETURN s;
END
$fn$;
-- what an account holds: the uploaded originals of all its companies, and what is on its way
CREATE FUNCTION public.tfai_storage_used(p_user bigint) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT sum(f.size_bytes) FROM public.tfai_store_file f JOIN public.tfai_company_holder h ON h.company_id = f.company_id AND h.valid_until IS NULL AND h.user_id = p_user WHERE f.role = 'INBOX' AND f.state = 'READY'), 0)::bigint
       + coalesce((SELECT sum(u.size_bytes) FROM public.tfai_upload u JOIN public.tfai_company_holder h ON h.company_id = u.company_id AND h.valid_until IS NULL AND h.user_id = p_user WHERE u.state = 'OPEN'), 0)::bigint
$fn$;
CREATE FUNCTION public.tfai_storage_limit_mb(p_user bigint) RETURNS integer LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT l.storage_mb FROM public.tfai_account_limit l WHERE l.user_id = p_user), (SELECT s.storage_mb FROM public.tfai_platform_setting s WHERE s.id = 1), 1000)
$fn$;

-- the administrator --------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_platform_settings_get_do(p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s public.tfai_platform_setting;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_administrator_only(p_user, true);
  SELECT * INTO s FROM public.tfai_platform_setting WHERE id = 1;
  RETURN jsonb_build_object('settings', jsonb_build_object('self_registration', coalesce(s.self_registration, false), 'registrations_per_day', coalesce(s.registrations_per_day, 5), 'platform_ai', coalesce(s.platform_ai, false),
      'ai_month_cents', coalesce(s.ai_month_cents, 0), 'ai_model', s.ai_model, 'storage_mb', coalesce(s.storage_mb, 1000), 'upload_way', coalesce(s.upload_way, 'DIRECT'), 'set_at', s.set_at),
    'drives', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', q.id, 'purpose', q.purpose, 'connected_at', q.connected_at, 'ended_at', q.ended_at, 'code', q.end_code)) ORDER BY q.purpose DESC), '[]'::jsonb)
                 FROM (SELECT DISTINCT ON (d.purpose) d.* FROM public.tfai_platform_drive d ORDER BY d.purpose, d.id DESC) q),
    'files', (SELECT jsonb_build_object('count', count(*), 'bytes', coalesce(sum(f.size_bytes), 0), 'missing', count(*) FILTER (WHERE f.missing_at IS NOT NULL),
                       'copied', count(c.copied_at) FILTER (WHERE c.sha256 = f.sha256), 'last_copy', max(c.copied_at),
                       'unchecked', (SELECT count(*) FROM public.tfai_store_unchecked()))
                FROM public.tfai_store_file f LEFT JOIN public.tfai_store_copy c ON c.company_id = f.company_id AND c.file_id = f.id WHERE f.state = 'READY'),
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', q.user_id, 'name', public.tfai_person_name(q.user_id), 'cpa', public.tfai_is_cpa_account(q.user_id), 'companies', q.n, 'used_bytes', public.tfai_storage_used(q.user_id),
                          'limit_mb', public.tfai_storage_limit_mb(q.user_id), 'own_limit', EXISTS (SELECT 1 FROM public.tfai_account_limit l WHERE l.user_id = q.user_id), 'suspended', public.tfai_account_suspended(q.user_id)) ORDER BY q.user_id), '[]'::jsonb)
                   FROM (SELECT z.user_id, sum(z.n) AS n FROM (SELECT h.user_id, 1 AS n FROM public.tfai_company_holder h JOIN public.tfai_company c ON c.id = h.company_id AND c.workspace_state <> 'DELETED' WHERE h.valid_until IS NULL
                           UNION ALL SELECT a.user_id, 0 FROM public.tfai_account_self a UNION ALL SELECT a.user_id, 0 FROM public.tfai_cpa_account a) z WHERE NOT public.tfai_is_administrator(z.user_id) GROUP BY z.user_id) q),
    'registration', jsonb_build_object('today', public.tfai_registered_today(), 'terms_version', (public.tfai_terms_now()).version, 'terms_at', (public.tfai_terms_now()).published_at),
    'self', (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', a.user_id, 'gmail', a.gmail, 'registered_at', a.registered_at) ORDER BY a.registered_at DESC, a.user_id), '[]'::jsonb) FROM public.tfai_account_self a),
    'wanted', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', w.name, 'gmail', w.gmail, 'asked_at', w.asked_at) ORDER BY w.asked_at, w.gmail), '[]'::jsonb) FROM public.tfai_cpa_wanted w WHERE w.state = 'WAITING'),
    'companies', (SELECT coalesce(jsonb_agg(jsonb_build_object('code', coalesce(public.tfai_company_code(c.id), left(c.id::text, 8)), 'account', public.tfai_person_name(h.user_id), 'records',
                      (SELECT count(*) FROM public.tfai_source_record x WHERE x.company_id = c.id) + (SELECT count(*) FROM public.tfai_txn_line x WHERE x.company_id = c.id)
                      + (SELECT count(*) FROM public.tfai_supplier_document x WHERE x.company_id = c.id) + (SELECT count(*) FROM public.tfai_customer_invoice x WHERE x.company_id = c.id)) ORDER BY h.user_id, c.created_at, c.id), '[]'::jsonb)
                    FROM public.tfai_company c JOIN public.tfai_company_holder h ON h.company_id = c.id AND h.valid_until IS NULL WHERE c.workspace_state <> 'DELETED' AND NOT public.tfai_is_administrator(h.user_id)),
    'ai', public.tfai_ai_overview());
END
$fn$;
CREATE FUNCTION public.tfai_platform_settings_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  s public.tfai_platform_setting;
  n public.tfai_platform_setting;
  k text;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  s := public.tfai_platform_settings();
  n := s;
  FOREACH k IN ARRAY '{self_registration,platform_ai}'::text[] LOOP
    IF p ? k AND jsonb_typeof(p -> k) <> 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', k)); END IF;
  END LOOP;
  n.self_registration := coalesce((p ->> 'self_registration')::boolean, s.self_registration);
  n.platform_ai := coalesce((p ->> 'platform_ai')::boolean, s.platform_ai);
  IF p ? 'registrations_per_day' THEN n.registrations_per_day := public.tfai_int_field(p, 'registrations_per_day', 0, 1000); END IF;
  IF p ? 'ai_month_cents' THEN n.ai_month_cents := public.tfai_int_field(p, 'ai_month_cents', 0, 10000000); END IF;
  IF p ? 'storage_mb' THEN n.storage_mb := public.tfai_int_field(p, 'storage_mb', 0, 1000000); END IF;
  IF n.self_registration AND NOT s.self_registration AND (public.tfai_terms_now()).version IS NULL THEN PERFORM public.tfai_refuse('E-TERMS-MISSING', '{"field": "self_registration"}'); END IF;
  IF p ? 'ai_model' THEN
    n.ai_model := nullif(btrim(coalesce(p ->> 'ai_model', '')), '');
    IF n.ai_model IS NOT NULL AND (public.tfai_ai_price_now(n.ai_model)).model IS NULL THEN PERFORM public.tfai_refuse('E-AI-PRICE', '{"field": "ai_model"}'); END IF;  -- a model without a price is never called
  END IF;
  IF p ? 'upload_way' THEN
    IF coalesce(p ->> 'upload_way', '') NOT IN ('DIRECT', 'SERVER') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "upload_way", "allowed": ["DIRECT", "SERVER"]}'); END IF;
    n.upload_way := p ->> 'upload_way';
  END IF;
  IF ROW(n.self_registration, n.registrations_per_day, n.platform_ai, n.ai_month_cents, n.ai_model, n.storage_mb, n.upload_way) IS DISTINCT FROM ROW(s.self_registration, s.registrations_per_day, s.platform_ai, s.ai_month_cents, s.ai_model, s.storage_mb, s.upload_way) THEN
    UPDATE public.tfai_platform_setting SET self_registration = n.self_registration, registrations_per_day = n.registrations_per_day, platform_ai = n.platform_ai, ai_month_cents = n.ai_month_cents, ai_model = n.ai_model, storage_mb = n.storage_mb,
           upload_way = n.upload_way, set_by_id = p_user, set_at = public.tfai_clock() WHERE id = 1;
    PERFORM public.tfai_audit(NULL::uuid, p_user, 'PLATFORM_SETTINGS_SET', 'platform', jsonb_build_object('self_registration', n.self_registration, 'platform_ai', n.platform_ai, 'storage_mb', n.storage_mb, 'ai_month_cents', n.ai_month_cents, 'upload_way', n.upload_way));
    PERFORM public.tfai_ai_again(NULL);
  END IF;
  RETURN public.tfai_platform_settings_get_do(p_user);
END
$fn$;
CREATE FUNCTION public.tfai_account_limit_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_id integer;
  v_mb integer;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  v_id := public.tfai_int_field(p, 'user_id', 1, 2147483647);
  v_mb := public.tfai_int_field(p, 'storage_mb', 0, 1000000);
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = v_id) OR public.tfai_is_client(v_id) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "user_id"}'); END IF;
  INSERT INTO public.tfai_account_limit AS l (user_id, storage_mb, set_by_id, set_at) VALUES (v_id, v_mb, p_user, public.tfai_clock())
  ON CONFLICT (user_id) DO UPDATE SET storage_mb = excluded.storage_mb, set_by_id = excluded.set_by_id, set_at = excluded.set_at;
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'ACCOUNT_LIMIT_SET', 'user:' || v_id, jsonb_build_object('name', public.tfai_person_name(v_id), 'storage_mb', v_mb));
  RETURN jsonb_build_object('user_id', v_id, 'limit_mb', v_mb, 'used_bytes', public.tfai_storage_used(v_id));
END
$fn$;
-- the server hands over the permission encrypted; the key stays with the server
CREATE FUNCTION public.tfai_platform_drive_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_purpose text := coalesce(p ->> 'purpose', '');
  v_n integer := 0;
  v_other text;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF v_purpose NOT IN ('FILES', 'BACKUP') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "purpose", "allowed": ["FILES", "BACKUP"]}'); END IF;
  IF coalesce(p ->> 'sealed', '') !~ '^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]+$' OR length(p ->> 'sealed') NOT BETWEEN 40 AND 4000 OR coalesce(p ->> 'key_mark', '') !~ '^[0-9a-f]{16}$' OR coalesce(p ->> 'account', '') !~ '^[0-9a-f]{64}$'
     OR coalesce(p ->> 'root_id', '') !~ '^[A-Za-z0-9_-]{10,200}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "sealed"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-platform-drive', 0));
  -- the copy must not lie in the account that it protects
  SELECT d.account_sha256 INTO v_other FROM public.tfai_platform_drive d WHERE d.purpose <> v_purpose AND d.ended_at IS NULL;
  IF v_other = p ->> 'account' THEN PERFORM public.tfai_refuse('E-STORE-SAME-ACCOUNT', '{"field": "account"}'); END IF;
  UPDATE public.tfai_platform_drive SET ended_at = public.tfai_clock(), end_code = 'E-STORE-REPLACED' WHERE purpose = v_purpose AND ended_at IS NULL;
  INSERT INTO public.tfai_platform_drive (purpose, sealed, key_mark, account_sha256, root_id, connected_by_id, connected_at) VALUES (v_purpose, p ->> 'sealed', p ->> 'key_mark', p ->> 'account', p ->> 'root_id', p_user, public.tfai_clock());
  PERFORM public.tfai_platform_settings();
  IF v_purpose = 'FILES' THEN v_n := public.tfai_store_open_all(); END IF;
  PERFORM public.tfai_log_fault_over(NULL::uuid, 'platform-drive:' || v_purpose);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'PLATFORM_DRIVE_CONNECTED', 'platform-drive:' || v_purpose, jsonb_build_object('purpose', v_purpose, 'companies', v_n));
  RETURN jsonb_build_object('purpose', v_purpose, 'state', 'CONNECTED', 'companies', v_n);
END
$fn$;
CREATE FUNCTION public.tfai_platform_drive_end_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_purpose text := coalesce(p ->> 'purpose', '');
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  UPDATE public.tfai_platform_drive SET ended_at = public.tfai_clock(), end_code = 'E-STORE-DISCONNECTED' WHERE purpose = v_purpose AND ended_at IS NULL;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "purpose"}'); END IF;
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'PLATFORM_DRIVE_ENDED', 'platform-drive:' || v_purpose, jsonb_build_object('purpose', v_purpose));
  RETURN jsonb_build_object('purpose', v_purpose, 'state', 'ENDED');
END
$fn$;

-- uploading ------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_upload_kinds() RETURNS TABLE (n int, kind text, folder text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT k.n, k.kind, k.folder FROM public.tfai_inbox_kinds() k UNION ALL VALUES (11, 'CONTRACT', '27-Corporation/Contracts'), (12, 'OTHER', 'Other')
$fn$;
-- the type goes by the end of the name: a browser names the same table differently on every system
CREATE FUNCTION public.tfai_upload_type(p_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE lower(substring(p_name FROM '\.([A-Za-z0-9]{2,5})$')) WHEN 'pdf' THEN 'application/pdf' WHEN 'jpg' THEN 'image/jpeg' WHEN 'jpeg' THEN 'image/jpeg' WHEN 'png' THEN 'image/png' WHEN 'csv' THEN 'text/csv' WHEN 'txt' THEN 'text/plain'
    WHEN 'xlsx' THEN 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' WHEN 'xls' THEN 'application/vnd.ms-excel'
    WHEN 'docx' THEN 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' WHEN 'doc' THEN 'application/msword' END
$fn$;
-- the file of this company with the same content: its name, its kind and the day it came; nothing is ever said about another company
CREATE FUNCTION public.tfai_upload_same(p_company uuid, p_sha text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('name', f.name, 'use', (SELECT u.kind FROM public.tfai_upload u WHERE u.company_id = f.company_id AND u.file_id = f.id ORDER BY u.created_at LIMIT 1), 'next', to_char(f.made_at AT TIME ZONE 'America/Toronto', 'YYYY-MM-DD')))
    FROM public.tfai_store_file f WHERE f.company_id = p_company AND f.role = 'INBOX' AND f.state = 'READY' AND f.sha256 = p_sha AND f.missing_at IS NULL ORDER BY f.made_at, f.id LIMIT 1
$fn$;
-- what was announced in the last seven days and did not arrive; the same file chosen again goes on where it stopped
CREATE FUNCTION public.tfai_uploads_open(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'year', q.year, 'kind', q.kind, 'at', q.created_at, 'by', public.tfai_person_name(q.user_id)) ORDER BY q.created_at, q.id), '[]'::jsonb)
    FROM (SELECT DISTINCT ON (u.sha256, u.year, u.kind) u.* FROM public.tfai_upload u WHERE u.company_id = p_company AND u.state IN ('OPEN', 'EXPIRED') AND u.created_at > public.tfai_clock() - interval '7 days'
             AND NOT EXISTS (SELECT 1 FROM public.tfai_store_file f WHERE f.company_id = u.company_id AND f.state = 'READY' AND f.sha256 = u.sha256) ORDER BY u.sha256, u.year, u.kind, u.created_at DESC) q
$fn$;
CREATE FUNCTION public.tfai_upload_begin_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text := coalesce(p ->> 'kind', '');
  v_name text;
  v_type text;
  v_year integer;
  v_size integer;
  v_sha text := lower(coalesce(p ->> 'sha256', ''));
  v_path text;
  v_period public.tfai_fiscal_period;
  v_lock date;
  v_holder integer;
  v_used bigint;
  v_max bigint;
  v_same jsonb;
  v_file text;
  u public.tfai_upload;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_is_store(p_company) THEN PERFORM public.tfai_refuse(CASE WHEN public.tfai_store_wanted(p_company) THEN 'E-STORE-ENDED' ELSE 'E-STORE-OWN-DRIVE' END, '{"field": "file"}'); END IF;
  IF (public.tfai_store_drive('FILES')).id IS NULL THEN PERFORM public.tfai_refuse('E-STORE-ENDED', '{"field": "file"}'); END IF;
  v_year := public.tfai_int_field(p, 'year', 1990, 2200);
  SELECT concat_ws('/', v_year, k.folder) INTO v_path FROM public.tfai_upload_kinds() k WHERE k.kind = v_kind;
  IF v_path IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'allowed', (SELECT jsonb_agg(k.kind ORDER BY k.n) FROM public.tfai_upload_kinds() k))); END IF;
  v_name := public.tfai_clean_filename(p ->> 'name');
  v_type := public.tfai_upload_type(v_name);
  IF v_type IS NULL THEN PERFORM public.tfai_refuse('E-UPLOAD-TYPE', jsonb_build_object('field', 'file', 'name', v_name)); END IF;
  IF NOT public.tfai_intake_int(p -> 'size', 1, 2000000000) THEN PERFORM public.tfai_refuse('E-UPLOAD-EMPTY', jsonb_build_object('field', 'file', 'name', v_name)); END IF;
  v_size := (p ->> 'size')::integer;
  IF v_size > 20971520 THEN PERFORM public.tfai_refuse('E-UPLOAD-SIZE', jsonb_build_object('field', 'file', 'name', v_name, 'max', 20, 'number', to_char(v_size / 1048576.0, 'FM999990.0'))); END IF;
  IF v_sha !~ '^[0-9a-f]{64}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "sha256"}'); END IF;
  -- a file that could never be worked on is refused before it is sent
  PERFORM public.tfai_store_open(p_company);
  PERFORM public.tfai_intake_bound(public.tfai_store_agent(), p_company);
  IF public.tfai_intake_gated(p_company) THEN RAISE EXCEPTION 'E-DATA-CLASS' USING ERRCODE = 'TFA01'; END IF;
  v_period := public.tfai_folder_period(p_company, v_path);
  v_lock := public.tfai_year_locked(p_company, v_period.end_date);
  IF v_lock IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'year', 'name', v_name, 'year', v_year, 'period_end', v_lock)); END IF;
  v_holder := public.tfai_holder(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-storage:' || v_holder, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-upload:' || p_company, 0));
  -- the same file again: what is open goes on, what is there is named
  SELECT * INTO u FROM public.tfai_upload x WHERE x.company_id = p_company AND x.user_id = p_user AND x.sha256 = v_sha AND x.size_bytes = v_size AND x.name = v_name AND x.year = v_year AND x.kind = v_kind AND x.state = 'OPEN' ORDER BY x.created_at DESC LIMIT 1;
  IF u.id IS NOT NULL THEN RETURN jsonb_build_object('upload_id', u.id, 'state', 'OPEN', 'name', u.name, 'way', (public.tfai_platform_settings()).upload_way); END IF;
  v_same := public.tfai_upload_same(p_company, v_sha);
  IF v_same IS NOT NULL THEN PERFORM public.tfai_refuse('E-UPLOAD-DUPLICATE', '{"field": "file"}'::jsonb || v_same); END IF;
  v_used := public.tfai_storage_used(v_holder);
  v_max := public.tfai_storage_limit_mb(v_holder)::bigint * 1048576;
  IF v_used + v_size > v_max THEN
    PERFORM public.tfai_refuse('E-UPLOAD-STORAGE', jsonb_build_object('field', 'file', 'name', v_name, 'max', to_char(v_max / 1048576.0, 'FM9999990.0'), 'use', to_char(v_used / 1048576.0, 'FM9999990.0'), 'number', to_char(v_size / 1048576.0, 'FM999990.0')));
  END IF;
  v_file := 'pf_' || replace(gen_random_uuid()::text, '-', '');
  INSERT INTO public.tfai_store_file (company_id, id, role, path, name, media_type, made_by_id, made_at) VALUES (p_company, v_file, 'INBOX', 'Inbox/' || v_path, v_name, v_type, p_user, public.tfai_clock());
  INSERT INTO public.tfai_upload (company_id, file_id, user_id, year, kind, name, media_type, size_bytes, sha256, created_at) VALUES (p_company, v_file, p_user, v_year, v_kind, v_name, v_type, v_size, v_sha, public.tfai_clock()) RETURNING * INTO u;
  RETURN jsonb_build_object('upload_id', u.id, 'state', 'OPEN', 'name', u.name, 'way', (public.tfai_platform_settings()).upload_way);
END
$fn$;
CREATE FUNCTION public.tfai_upload_finish_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE u public.tfai_upload;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  SELECT * INTO u FROM public.tfai_upload x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'upload_id') AND x.user_id = p_user;
  IF u.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "upload_id"}'); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('upload_id', u.id, 'state', u.state, 'name', u.name, 'code', u.code, 'size', u.size_bytes));
END
$fn$;
-- one opening of one file: who may see it is asked here, the bytes go through the server with a ticket for one minute
CREATE FUNCTION public.tfai_document_open_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f public.tfai_store_file;
  v_ticket text;
  v_id text := p ->> 'file_id';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  -- a paper of the records is opened as the copy that its figures refer to
  IF v_id IS NULL AND p ? 'source_id' THEN SELECT q.copy_file_id INTO v_id FROM public.tfai_source_record q WHERE q.company_id = p_company AND q.id = public.tfai_uuid(p ->> 'source_id'); END IF;
  SELECT * INTO f FROM public.tfai_store_file x WHERE x.company_id = p_company AND x.id = v_id AND x.state = 'READY';
  IF f.id IS NULL OR (f.role = 'RESULT' AND public.tfai_is_client(p_user) AND NOT EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = p_company AND r.output_id::text = f.origin)) THEN
    PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "file_id"}');
  END IF;
  IF f.missing_at IS NOT NULL THEN PERFORM public.tfai_refuse('E-FILE-MISSING', jsonb_build_object('field', 'file_id', 'name', f.name)); END IF;
  IF (public.tfai_store_drive('FILES')).id IS NULL THEN PERFORM public.tfai_refuse('E-STORE-ENDED', '{"field": "file_id"}'); END IF;
  DELETE FROM public.tfai_store_ticket t WHERE t.made_at < public.tfai_clock() - interval '1 hour';
  -- the opening of a paper of a client by the CPA is part of the record, once an hour for each file
  IF public.tfai_lead_role(p_company) = 'CPA' AND NOT public.tfai_is_client(p_user) AND f.role <> 'RESULT'
     AND NOT EXISTS (SELECT 1 FROM public.tfai_store_ticket t WHERE t.of_company = p_company AND t.file_id = f.id AND t.by_user = p_user AND t.made_at > public.tfai_clock() - interval '1 hour') THEN
    PERFORM public.tfai_audit(p_company, p_user, 'FILE_OPENED', 'file:' || f.id, jsonb_build_object('name', left(f.name, 120)));
  END IF;
  v_ticket := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  INSERT INTO public.tfai_store_ticket (ticket_sha256, of_company, file_id, by_user, made_at) VALUES (encode(sha256(convert_to(v_ticket, 'UTF8')), 'hex'), p_company, f.id, p_user, public.tfai_clock());
  RETURN jsonb_build_object('ticket', v_ticket, 'file_id', f.id, 'name', f.name, 'media_type', f.media_type, 'size', f.size_bytes, 'revision', f.revision, 'sha256', f.sha256, 'md5', f.md5);
END
$fn$;
-- what the CPA gives free: from then on the client of this company sees the figures and may download the files
CREATE FUNCTION public.tfai_result_release_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_ids uuid[];
  o public.tfai_output;
  v_n integer := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_holder_only(p_company, p_user);
  IF jsonb_typeof(p -> 'output_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'output_ids') NOT BETWEEN 1 AND 100 THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "output_ids"}'); END IF;
  SELECT array_agg(DISTINCT public.tfai_uuid(x)) INTO v_ids FROM jsonb_array_elements_text(p -> 'output_ids') x;
  IF (SELECT count(*) FROM public.tfai_output q WHERE q.company_id = p_company AND q.id = ANY (v_ids) AND q.state = 'WRITTEN') <> cardinality(v_ids) THEN PERFORM public.tfai_refuse('E-RELEASE-STATE', '{"field": "output_ids"}'); END IF;
  FOR o IN SELECT * FROM public.tfai_output q WHERE q.company_id = p_company AND q.id = ANY (v_ids) ORDER BY q.name LOOP
    INSERT INTO public.tfai_release_result (company_id, output_id, released_by_id, released_at) VALUES (p_company, o.id, p_user, public.tfai_clock()) ON CONFLICT DO NOTHING;
    IF FOUND THEN
      v_n := v_n + 1;
      PERFORM public.tfai_audit(p_company, p_user, 'RESULT_RELEASED', 'output:' || o.id, jsonb_build_object('name', o.name));
    END IF;
  END LOOP;
  RETURN jsonb_build_object('released', v_n, 'state', 'RELEASED');
END
$fn$;
-- what is kept from the client of a CPA until the CPA releases it
CREATE FUNCTION public.tfai_held(p_company uuid, p_user bigint) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(public.tfai_is_client(p_user), false) AND (public.tfai_is_store(p_company) OR public.tfai_store_wanted(p_company))
$fn$;
-- a paper that the client may not see yet: it shows that it is there, without a figure and without a file
CREATE FUNCTION public.tfai_output_held(o public.tfai_output) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_held(o.company_id, public.tfai_ctx_user_id()) AND NOT EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = o.company_id AND r.output_id = o.id)
$fn$;

-- the work of the server on the platform's Drive ---------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_store_place(p_company uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.key FROM public.tfai_store s WHERE s.company_id = p_company
$fn$;
-- the folders that the papers of these companies need: here they are only names, the real ones are made when a file goes into them
CREATE FUNCTION public.tfai_store_desk_folders(p_ok uuid[]) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  FOR i IN 1..6 LOOP
    v := (SELECT jsonb_agg(x) FROM jsonb_array_elements(public.tfai_desk_folders(p_ok, 'platform')) x WHERE x ? 'company_id');
    EXIT WHEN v IS NULL;
    INSERT INTO public.tfai_drive_folder AS t (company_id, path, parent_id, folder_id, tried_at)
    SELECT (x ->> 'company_id')::uuid, x ->> 'path', x ->> 'parent_id', coalesce(x ->> 'folder_id', 'pd_' || replace(gen_random_uuid()::text, '-', '')), public.tfai_clock() FROM jsonb_array_elements(v) x
    ON CONFLICT (coalesce(company_id, '00000000-0000-0000-0000-000000000000'::uuid), path) DO UPDATE SET parent_id = excluded.parent_id, folder_id = excluded.folder_id, code = NULL, tried_at = excluded.tried_at, moved = false;
  END LOOP;
END
$fn$;
CREATE FUNCTION public.tfai_store_file_json(f public.tfai_store_file) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('file_id', f.id, 'company_id', f.company_id, 'key', public.tfai_store_place(f.company_id), 'path', f.path, 'name', f.name, 'media_type', f.media_type, 'drive_id', f.drive_id, 'state', f.state,
    'size', f.size_bytes, 'sha256', f.sha256, 'revision', f.revision))
$fn$;
-- the files that nobody has looked at since the last restore, of the installation or of the company alone
CREATE FUNCTION public.tfai_store_unchecked() RETURNS SETOF public.tfai_store_file LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.* FROM public.tfai_store w JOIN public.tfai_store_file s ON s.company_id = w.company_id AND s.state = 'READY'
   WHERE coalesce(s.checked_at, s.made_at) < greatest(w.check_from, (SELECT max(q.restored_at) FROM public.tfai_company_quarantine q WHERE q.company_id = w.company_id))
$fn$;
-- a file that is missing comes back from its original or from the encrypted copy
CREATE FUNCTION public.tfai_store_back() RETURNS TABLE (company_id uuid, file_id text, tried_at timestamptz, missing_at timestamptz, from_id text, copy_id text, key_mark text, cipher_sha256 text)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.company_id, s.id, s.tried_at, s.missing_at, z.id, k.drive_id, k.key_mark, k.cipher_sha256 FROM public.tfai_store_file s
    LEFT JOIN public.tfai_store_file z ON s.role = 'PROCESSED' AND z.company_id = s.company_id AND z.id = s.origin AND z.state = 'READY' AND z.missing_at IS NULL AND z.sha256 = s.sha256
    LEFT JOIN public.tfai_store_copy k ON k.company_id = s.company_id AND k.file_id = s.id AND k.copied_at IS NOT NULL AND k.sha256 = s.sha256 AND k.account_sha256 = (public.tfai_store_drive('BACKUP')).account_sha256
   WHERE s.state = 'READY' AND s.missing_at IS NOT NULL AND (z.id IS NOT NULL OR k.file_id IS NOT NULL)
$fn$;
CREATE FUNCTION public.tfai_store_seen(p_company uuid, p_file text, p_root text, p_place text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_file IS NOT NULL THEN coalesce((SELECT jsonb_build_object('status', 'OK', 'sha256', s.sha256, 'bytes_read', s.size_bytes::text,
      'm1', jsonb_build_object('head_revision', s.revision, 'sha256', s.sha256, 'trashed', false, 'parent_count', 1, 'shared_drive', false, 'chain', jsonb_build_array(p_root, 'ph_' || p_place, 'platform')))
    FROM public.tfai_store_file s WHERE s.company_id = p_company AND s.id = p_file AND s.state = 'READY' AND s.missing_at IS NULL), '{"status": "NOT_FOUND"}'::jsonb) END
$fn$;
-- a restored company: when every file was looked at, and every missing one was looked for in the backup, the result is kept as the restore sweep that its release needs
CREATE FUNCTION public.tfai_store_swept(p_company uuid, p_backup uuid) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_place text := public.tfai_store_place(p_company);
  v_run text;
  v_seen timestamptz;
  r record;
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_store_unchecked() x WHERE x.company_id = p_company) OR EXISTS (SELECT 1 FROM public.tfai_store_back() x WHERE x.company_id = p_company AND x.tried_at IS NULL)
     OR NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding b WHERE b.company_id = p_company AND b.agent_id = public.tfai_store_agent() AND b.status = 'ACTIVE') THEN RETURN false; END IF;
  SELECT max(s.checked_at) INTO v_seen FROM public.tfai_store_file s WHERE s.company_id = p_company AND s.state = 'READY';
  IF EXISTS (SELECT 1 FROM public.tfai_sweep_run w WHERE w.company_id = p_company AND w.mode = 'RESTORE' AND w.backup_id = p_backup AND w.finished_at IS NOT NULL AND (v_seen IS NULL OR w.window_to IS NULL OR w.window_to >= v_seen)) THEN RETURN false; END IF;
  v_run := public.tfai_op_sweep_start(jsonb_build_object('company_id', p_company, 'mode', 'RESTORE', 'backup_id', p_backup)) ->> 'sweep_run_id';
  FOR r IN SELECT DISTINCT ON (b.source_id) b.source_id, b.binding_no, b.copy_file_id, b.inbox_file_id FROM public.tfai_custody_binding b
             JOIN public.tfai_source_record s ON s.company_id = b.company_id AND s.id = b.source_id AND s.integrity_state = 'VERIFIED'
            WHERE b.company_id = p_company ORDER BY b.source_id, b.binding_no DESC LOOP
    PERFORM public.tfai_op_custody_observe(jsonb_build_object('sweep_run_id', v_run, 'source_id', r.source_id, 'binding_no', r.binding_no, 'observed_at', coalesce(v_seen, public.tfai_clock()),
      'copy', public.tfai_store_seen(p_company, r.copy_file_id, 'pp_' || v_place, v_place), 'inbox', public.tfai_store_seen(p_company, r.inbox_file_id, 'pi_' || v_place, v_place)));
  END LOOP;
  PERFORM public.tfai_op_sweep_finish(jsonb_build_object('sweep_run_id', v_run, 'skipped', '0'));
  RETURN true;
END
$fn$;
-- step 17 of the recovery for a company without an outside ledger: its files were looked at, nothing that was approved waits to be entered elsewhere, and so there is no ledger to
-- compare it with. skip: companies that an earlier step left open. The others say why they stay frozen; one with an outside ledger is released with company_release.
CREATE FUNCTION public.tfai_op_restore_release(p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  q public.tfai_company_quarantine;
  v_why text;
  v_out jsonb := '[]';
BEGIN
  FOR q IN SELECT x.* FROM public.tfai_company_quarantine x WHERE x.state = 'QUARANTINED' ORDER BY x.company_id FOR UPDATE LOOP
    v_why := CASE WHEN coalesce(p -> 'skip', '[]'::jsonb) ? q.company_id::text THEN 'OPEN_IN_AN_EARLIER_STEP'
                  WHEN NOT EXISTS (SELECT 1 FROM public.tfai_sweep_run w WHERE w.company_id = q.company_id AND w.mode = 'RESTORE' AND w.backup_id = q.backup_id AND w.complete) THEN 'FILES_NOT_LOOKED_AT'
                  WHEN EXISTS (SELECT 1 FROM public.tfai_ledger_designation d WHERE d.company_id = q.company_id AND d.superseded_at IS NULL) THEN 'OUTSIDE_LEDGER'
                  WHEN EXISTS (SELECT 1 FROM public.tfai_restore_obligation o WHERE o.company_id = q.company_id AND o.backup_id = q.backup_id) THEN 'APPROVED_ENTRIES' END;
    IF v_why IS NULL THEN
      BEGIN
        UPDATE public.tfai_company_quarantine SET state = 'RELEASED', released_at = public.tfai_clock() WHERE company_id = q.company_id AND backup_id = q.backup_id;
        INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
        VALUES (q.company_id, NULL, 'OPERATOR', 'COMPANY_RELEASED', 'company:' || q.company_id, jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', NULL, 'checks', 0));
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN v_why := SQLERRM;
      END;
    END IF;
    v_out := v_out || jsonb_build_object('company_id', q.company_id, 'released', v_why IS NULL, 'why', v_why);
  END LOOP;
  RETURN jsonb_build_object('companies', v_out, 'instance_normal', public.tfai_instance_release_if_done());
END
$fn$;
CREATE FUNCTION public.tfai_store_next(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_agent uuid := public.tfai_store_agent();
  v_now timestamptz := public.tfai_clock();
  v_ok uuid[] := '{}';
  c record;
  r record;
  f public.tfai_store_file;
  g public.tfai_store_file;
  u public.tfai_upload;
  o public.tfai_output;
  v_out jsonb;
  w jsonb;
BEGIN
  FOR c IN SELECT b.company_id FROM public.tfai_agent_binding b WHERE b.agent_id = v_agent AND b.status = 'ACTIVE'
             AND NOT EXISTS (SELECT 1 FROM public.tfai_company_quarantine q WHERE q.company_id = b.company_id AND q.state = 'QUARANTINED') ORDER BY b.company_id LOOP  -- a restored company takes nothing new before its release
    BEGIN
      PERFORM public.tfai_intake_bound(v_agent, c.company_id);
      v_ok := v_ok || c.company_id;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      CONTINUE;  -- frozen, archived or the path not permitted: this company waits, the others go on
    END;
  END LOOP;
  -- an upload that nobody finished: after a day it is over, and what came of it goes to the trash
  FOR u IN SELECT * FROM public.tfai_upload x WHERE x.state = 'OPEN' AND x.created_at < v_now - interval '1 day' AND x.company_id = ANY (v_ok) LIMIT 50 LOOP
    UPDATE public.tfai_upload SET state = 'EXPIRED', code = 'E-UPLOAD-EXPIRED', closed_at = v_now WHERE company_id = u.company_id AND id = u.id;
    UPDATE public.tfai_store_file SET state = 'REFUSED', code = 'E-UPLOAD-EXPIRED' WHERE company_id = u.company_id AND id = u.file_id AND state = 'PLANNED' RETURNING * INTO f;
    IF f.drive_id IS NOT NULL THEN INSERT INTO public.tfai_store_trash (drive_id, asked_at) VALUES (f.drive_id, v_now) ON CONFLICT DO NOTHING; END IF;
  END LOOP;
  -- a corrected name or place is a matter of the records: nobody but the administrator sees that Drive
  FOR r IN SELECT z.company_id, z.source_id, z.name, sr.copy_file_id FROM public.tfai_copy_name_due(v_ok) z JOIN public.tfai_source_record sr ON sr.company_id = z.company_id AND sr.id = z.source_id LOOP
    UPDATE public.tfai_store_file SET name = left(r.name, 300) WHERE company_id = r.company_id AND id = r.copy_file_id;
    UPDATE public.tfai_copy_name SET named_at = v_now, code = NULL WHERE company_id = r.company_id AND source_id = r.source_id;
  END LOOP;
  FOR r IN SELECT z.* FROM public.tfai_copy_move_due(v_ok) z LOOP
    UPDATE public.tfai_store_file SET path = CASE WHEN r.archive THEN '90-Archive/' ELSE '30-Processed/' END || r.year_name WHERE company_id = r.company_id AND id = r.copy_file_id AND r.year_name IS NOT NULL;
    UPDATE public.tfai_copy_move SET moved_at = v_now, code = NULL WHERE company_id = r.company_id AND copy_file_id = r.copy_file_id;
  END LOOP;
  -- the copy of an accepted file, which is the one that the figures refer to
  SELECT i.company_id, i.file_id, i.folder INTO r FROM public.tfai_inbox_file i JOIN public.tfai_store_file s ON s.company_id = i.company_id AND s.id = i.file_id AND s.state = 'READY' AND s.revision = i.revision AND s.missing_at IS NULL
    LEFT JOIN public.tfai_store_file k ON k.company_id = i.company_id AND k.role = 'PROCESSED' AND k.origin = i.file_id
   WHERE i.company_id = ANY (v_ok) AND i.state = 'ACCEPTED' AND i.gone_at IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_intake_receipt x WHERE x.company_id = i.company_id AND x.inbox_file_id = i.file_id AND x.inbox_revision = i.revision)
     AND (k.id IS NULL OR (k.state <> 'REFUSED' AND k.tries < 5 AND (k.tried_at IS NULL OR k.tried_at < v_now - interval '5 minutes')))
   ORDER BY i.decided_at NULLS FIRST, i.first_seen, i.file_id LIMIT 1;
  IF r.file_id IS NOT NULL THEN
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = r.company_id AND s.id = r.file_id;
    SELECT * INTO g FROM public.tfai_store_file s WHERE s.company_id = r.company_id AND s.role = 'PROCESSED' AND s.origin = r.file_id;
    IF g.id IS NULL THEN
      INSERT INTO public.tfai_store_file (company_id, id, role, path, name, media_type, origin, made_at)
      VALUES (r.company_id, 'pf_' || replace(gen_random_uuid()::text, '-', ''), 'PROCESSED', concat_ws('/', '30-Processed', public.tfai_folder_hint(r.folder) ->> 'year'), left(coalesce(public.tfai_inbox_copy_name(r.company_id, f.name, r.folder), f.name), 300), f.media_type, f.id, v_now)
      RETURNING * INTO g;
    END IF;
    UPDATE public.tfai_store_file SET tries = tries + 1, tried_at = v_now WHERE company_id = g.company_id AND id = g.id;
    RETURN jsonb_build_object('kind', 'COPY', 'from', public.tfai_store_file_json(f), 'to', public.tfai_store_file_json(g));
  END IF;
  -- the text of a table or of a ledger report
  FOR w IN SELECT x FROM jsonb_array_elements(public.tfai_agent_work(v_agent)) x WHERE x ->> 'action' IN ('PARSE', 'READ', 'FULL_PARSE') LOOP
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = (w ->> 'company_id')::uuid AND s.id = w ->> 'copy_file_id' AND s.state = 'READY' AND s.missing_at IS NULL;
    CONTINUE WHEN f.id IS NULL OR f.company_id <> ALL (v_ok) OR f.tries >= 5 OR f.tried_at > v_now - interval '5 minutes';
    UPDATE public.tfai_store_file SET tries = tries + 1, tried_at = v_now WHERE company_id = f.company_id AND id = f.id;
    RETURN jsonb_build_object('kind', 'READ', 'file', public.tfai_store_file_json(f), 'work', w);
  END LOOP;
  -- the papers, one at a time
  IF cardinality(v_ok) > 0 THEN
    PERFORM public.tfai_cpa_step(v_ok);
    PERFORM public.tfai_outdated_remake(v_ok);
    PERFORM public.tfai_payslip_zips(v_ok);
    PERFORM public.tfai_store_desk_folders(v_ok);
    FOR o IN SELECT * FROM public.tfai_output x WHERE x.company_id = ANY (v_ok) AND x.state = 'REQUESTED' AND x.tries >= 3 AND (x.tried_at IS NULL OR x.tried_at <= v_now - interval '10 minutes') FOR UPDATE LOOP
      PERFORM public.tfai_output_failed(o.company_id, o.id, coalesce(o.code, 'E-OUTPUT-NO-ANSWER'));
    END LOOP;
    SELECT x.* INTO o FROM public.tfai_output x WHERE x.company_id = ANY (v_ok) AND x.state = 'REQUESTED' AND x.tries < 3 AND (x.tried_at IS NULL OR x.tried_at <= v_now - interval '10 minutes')
       AND NOT EXISTS (SELECT 1 FROM public.tfai_output e WHERE e.company_id = x.company_id AND e.report = x.report AND public.tfai_output_line(e) = public.tfai_output_line(x) AND e.variant = x.variant AND e.state = 'REQUESTED' AND e.version_no < x.version_no)
       AND EXISTS (SELECT 1 FROM public.tfai_drive_folder d WHERE d.company_id = x.company_id AND d.path = x.folder AND d.folder_id IS NOT NULL)
     ORDER BY x.tries, x.requested_at, x.id LIMIT 1 FOR UPDATE;
    IF o.id IS NOT NULL THEN
      UPDATE public.tfai_output SET tries = tries + 1, tried_at = v_now WHERE company_id = o.company_id AND id = o.id;
      INSERT INTO public.tfai_store_file (company_id, id, role, path, name, media_type, origin, made_at)
      SELECT o.company_id, 'pf_' || replace(gen_random_uuid()::text, '-', ''), 'RESULT', o.folder, o.name || '.' || lower(z.fmt),
             CASE z.fmt WHEN 'PDF' THEN 'application/pdf' WHEN 'CSV' THEN 'text/csv' WHEN 'ZIP' THEN 'application/zip' ELSE 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' END, o.id::text, v_now
        FROM public.tfai_output_kinds() k, unnest(k.formats) z (fmt) WHERE k.report = o.report
         AND NOT EXISTS (SELECT 1 FROM public.tfai_store_file s WHERE s.company_id = o.company_id AND s.origin = o.id::text AND s.name = o.name || '.' || lower(z.fmt));
      v_out := jsonb_build_object('output_id', o.id, 'company_id', o.company_id, 'name', o.name, 'path', o.folder, 'spec', o.spec::text, 'spec_sha256', o.spec_sha256, 'totals', o.totals,
        'formats', (SELECT to_jsonb(k.formats) FROM public.tfai_output_kinds() k WHERE k.report = o.report));
      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN  -- the ciphertext; only the Worker can read it
        v_out := v_out || jsonb_build_object('secrets', (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', e.id, 'cipher', e.sin_cipher, 'key', e.sin_key) ORDER BY e.code), '[]'::jsonb)
          FROM public.tfai_employee e WHERE e.company_id = o.company_id AND e.sin_cipher IS NOT NULL AND strpos(o.spec::text, '{{SIN:' || e.id || '}}') > 0));
      END IF;
      RETURN jsonb_build_object('kind', 'OUTPUT', 'output', v_out, 'files', (SELECT jsonb_agg(public.tfai_store_file_json(s) ORDER BY s.name) FROM public.tfai_store_file s WHERE s.company_id = o.company_id AND s.origin = o.id::text));
    END IF;
  END IF;
  SELECT t.drive_id INTO r FROM public.tfai_store_trash t WHERE t.done_at IS NULL AND t.tries < 10 AND (t.tried_at IS NULL OR t.tried_at < v_now - interval '1 hour') ORDER BY t.asked_at LIMIT 1;
  IF r.drive_id IS NOT NULL THEN
    UPDATE public.tfai_store_trash SET tries = tries + 1, tried_at = v_now WHERE drive_id = r.drive_id;
    RETURN jsonb_build_object('kind', 'TRASH', 'drive_id', r.drive_id);
  END IF;
  SELECT x.* INTO r FROM public.tfai_store_back() x WHERE x.tried_at IS NULL OR x.tried_at < v_now - interval '1 hour' ORDER BY x.missing_at, x.file_id LIMIT 1;
  IF r.file_id IS NOT NULL THEN
    UPDATE public.tfai_store_file SET tried_at = v_now WHERE company_id = r.company_id AND id = r.file_id RETURNING * INTO f;
    SELECT * INTO g FROM public.tfai_store_file s WHERE s.company_id = r.company_id AND s.id = r.from_id;
    RETURN jsonb_strip_nulls(jsonb_build_object('kind', 'RECOVER', 'file', public.tfai_store_file_json(f), 'from', CASE WHEN g.id IS NOT NULL THEN public.tfai_store_file_json(g) END,
      'copy', CASE WHEN g.id IS NULL THEN jsonb_build_object('drive_id', r.copy_id, 'key_mark', r.key_mark, 'cipher_sha256', r.cipher_sha256) END));
  END IF;
  -- after a restore every file is asked for once, and then the result of a restored company is kept
  SELECT * INTO f FROM public.tfai_store_unchecked() s WHERE s.tried_at IS NULL OR s.tried_at < v_now - interval '1 hour' ORDER BY s.company_id, s.made_at, s.id LIMIT 1;
  IF f.id IS NOT NULL THEN
    UPDATE public.tfai_store_file SET tried_at = v_now WHERE company_id = f.company_id AND id = f.id;
    RETURN jsonb_build_object('kind', 'CHECK', 'file', public.tfai_store_file_json(f));
  END IF;
  FOR c IN SELECT q.company_id, q.backup_id FROM public.tfai_company_quarantine q JOIN public.tfai_store w ON w.company_id = q.company_id WHERE q.state = 'QUARANTINED' ORDER BY q.company_id LOOP
    PERFORM public.tfai_store_swept(c.company_id, c.backup_id);
  END LOOP;
  -- once a month every file is asked for: is it still there, and is it the same
  IF p -> 'check' = 'true'::jsonb THEN
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.state = 'READY' AND (s.tried_at IS NULL OR s.tried_at < v_now - interval '1 hour') AND coalesce(s.checked_at, s.made_at) < v_now - CASE WHEN s.missing_at IS NULL THEN interval '30 days' ELSE interval '1 day' END ORDER BY coalesce(s.checked_at, s.made_at), s.id LIMIT 1;
    IF f.id IS NOT NULL THEN
      UPDATE public.tfai_store_file SET tried_at = v_now WHERE company_id = f.company_id AND id = f.id;
      RETURN jsonb_build_object('kind', 'CHECK', 'file', public.tfai_store_file_json(f));
    END IF;
  END IF;
  RETURN NULL;
END
$fn$;
-- the same file as the server sees it in Google Drive: size, fingerprints, version, in the right folder, not in the trash
CREATE FUNCTION public.tfai_store_meta_fault(f public.tfai_store_file, m jsonb) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN jsonb_typeof(m) IS DISTINCT FROM 'object' OR f.drive_id IS NULL OR m ->> 'drive_id' IS DISTINCT FROM f.drive_id THEN 'E-STORE-NOT-THERE'
              WHEN m -> 'trashed' IS DISTINCT FROM 'false'::jsonb THEN 'E-STORE-TRASHED'
              WHEN coalesce(m ->> 'size', '') !~ '^[1-9][0-9]{0,8}$' OR coalesce(m ->> 'sha256', '') !~ '^[0-9a-f]{64}$' OR coalesce(m ->> 'md5', '') !~ '^[0-9a-f]{32}$' OR coalesce(m ->> 'revision', '') !~ '^[A-Za-z0-9_:.-]{1,200}$' THEN 'E-STORE-META'
              WHEN m ->> 'parent' IS DISTINCT FROM (SELECT d.drive_id FROM public.tfai_store_folder d WHERE d.company_id = f.company_id AND d.path = f.path) THEN 'E-STORE-PLACE' END
$fn$;
CREATE FUNCTION public.tfai_store_received(u public.tfai_upload, m jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f public.tfai_store_file;
  v_now timestamptz := public.tfai_clock();
  v_code text;
  v_folder text;
  v_old text;
  v_same jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-upload:' || u.company_id, 0));
  SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = u.company_id AND s.id = u.file_id FOR UPDATE;
  v_code := public.tfai_store_meta_fault(f, m);
  IF v_code = 'E-STORE-NOT-THERE' THEN RETURN jsonb_build_object('state', 'OPEN'); END IF;  -- not finished yet: it can still go on
  IF v_code IS NULL AND ((m ->> 'size')::bigint <> u.size_bytes OR m ->> 'sha256' <> u.sha256) THEN v_code := 'E-UPLOAD-DIFFERENT'; END IF;
  IF v_code IS NULL THEN  -- the same file was sent twice at the same time: the first one counts, nothing is stored twice
    v_same := public.tfai_upload_same(u.company_id, u.sha256);
    IF v_same IS NOT NULL THEN v_code := 'E-UPLOAD-DUPLICATE'; END IF;
  END IF;
  IF v_code IS NOT NULL THEN
    UPDATE public.tfai_upload SET state = 'REFUSED', code = v_code, closed_at = v_now WHERE company_id = u.company_id AND id = u.id;
    UPDATE public.tfai_store_file SET state = 'REFUSED', code = v_code WHERE company_id = f.company_id AND id = f.id;
    INSERT INTO public.tfai_store_trash (drive_id, asked_at) VALUES (f.drive_id, v_now) ON CONFLICT DO NOTHING;
    PERFORM public.tfai_audit(u.company_id, u.user_id, 'FILE_UPLOAD_REFUSED', 'file:' || f.id, jsonb_build_object('name', left(f.name, 120), 'code', v_code));
    RETURN jsonb_build_object('state', 'REFUSED', 'code', v_code, 'name', f.name) || coalesce(v_same, '{}'::jsonb);
  END IF;
  -- the same content as an original that is missing: it takes its place, and the figures have their paper again
  SELECT s.id INTO v_old FROM public.tfai_store_file s WHERE s.company_id = u.company_id AND s.role = 'INBOX' AND s.state = 'READY' AND s.missing_at IS NOT NULL AND s.sha256 = u.sha256 AND s.size_bytes = u.size_bytes ORDER BY s.made_at, s.id LIMIT 1;
  IF v_old IS NOT NULL THEN
    UPDATE public.tfai_store_file SET state = 'REFUSED', code = 'E-STORE-REPLACED', drive_id = NULL WHERE company_id = f.company_id AND id = f.id;
    UPDATE public.tfai_store_file SET drive_id = f.drive_id, missing_at = NULL, checked_at = v_now, code = NULL WHERE company_id = f.company_id AND id = v_old RETURNING * INTO f;
    UPDATE public.tfai_upload SET state = 'RECEIVED', code = 'E-STORE-REPLACED', closed_at = v_now WHERE company_id = u.company_id AND id = u.id;
    PERFORM public.tfai_audit(u.company_id, u.user_id, 'FILE_BACK', 'file:' || f.id, jsonb_build_object('name', left(f.name, 120)));
    RETURN jsonb_build_object('state', 'RECEIVED', 'name', f.name, 'back', true);
  END IF;
  UPDATE public.tfai_store_file SET state = 'READY', revision = m ->> 'revision', size_bytes = (m ->> 'size')::bigint, sha256 = m ->> 'sha256', md5 = m ->> 'md5', checked_at = v_now, code = NULL WHERE company_id = f.company_id AND id = f.id;
  UPDATE public.tfai_upload SET state = 'RECEIVED', closed_at = v_now WHERE company_id = u.company_id AND id = u.id;
  v_folder := substr(f.path, 7);
  INSERT INTO public.tfai_inbox_folder AS d (company_id, path, last_seen) VALUES (u.company_id, v_folder, v_now) ON CONFLICT (company_id, path) DO UPDATE SET last_seen = excluded.last_seen, gone_at = NULL;
  PERFORM public.tfai_inbox_see(u.company_id, f.id, m ->> 'revision', f.name, v_folder, false);
  UPDATE public.tfai_inbox_file SET sha256 = m ->> 'sha256' WHERE company_id = u.company_id AND file_id = f.id;
  PERFORM public.tfai_audit(u.company_id, u.user_id, 'FILE_UPLOADED', 'file:' || f.id, jsonb_build_object('name', left(f.name, 120), 'folder', v_folder));
  RETURN jsonb_build_object('state', 'RECEIVED', 'name', f.name);
END
$fn$;
CREATE FUNCTION public.tfai_store_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
  v_now timestamptz := public.tfai_clock();
  v_cid uuid := public.tfai_uuid(p ->> 'company_id');
  v_agent uuid;
  d public.tfai_platform_drive;
  f public.tfai_store_file;
  g public.tfai_store_file;
  u public.tfai_upload;
  o public.tfai_output;
  v_old public.tfai_output;
  t record;
  m jsonb := p -> 'meta';
  v jsonb;
  v_files jsonb := '[]'::jsonb;
  v_archived jsonb := '[]'::jsonb;
  v_vers jsonb;
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  -- the permission of the Drive
  IF p_step = 'DRIVE' THEN
    d := public.tfai_store_drive(coalesce(p ->> 'purpose', 'FILES'));
    RETURN jsonb_build_object('ok', true, 'result', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object('id', d.id, 'sealed', d.sealed, 'key_mark', d.key_mark, 'root_id', d.root_id, 'account', d.account_sha256) END);
  ELSIF p_step = 'DRIVE_ENDED' THEN  -- Google refused the permission: uploads and openings stop, every page says so, the administrator is told
    IF coalesce(p ->> 'code', '') !~ '^E-[A-Z0-9-]{1,60}$' THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    UPDATE public.tfai_platform_drive SET ended_at = v_now, end_code = p ->> 'code' WHERE id::text = p ->> 'id' AND ended_at IS NULL RETURNING * INTO d;
    IF FOUND THEN
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) VALUES (NULL, NULL, 'SYSTEM', 'PLATFORM_DRIVE_ENDED', 'platform-drive:' || d.purpose, jsonb_build_object('purpose', d.purpose, 'code', d.end_code));
      PERFORM public.tfai_log_put(NULL::uuid, 'FAULT', 'E-STORE-ENDED', 'SYSTEM', false, CASE d.purpose WHEN 'FILES' THEN 'The connection to the Drive of the platform ended. Uploading and opening files stop until the administrator connects it again.'
        ELSE 'The connection to the backup account ended. New files are not copied until the administrator connects it again.' END, 'platform-drive:' || d.purpose, NULL, NULL);
    END IF;
    RETURN '{"ok": true}';
  ELSIF p_step = 'FOLDER' THEN  -- the number of a folder is fixed before the folder is made, so that two calls make one folder
    IF v_cid IS NULL OR NOT public.tfai_is_store(v_cid) OR coalesce(p ->> 'drive_id', '') !~ '^[A-Za-z0-9_-]{1,200}$' OR coalesce(p ->> 'root_id', '') = '' THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    INSERT INTO public.tfai_store_folder AS x (company_id, path, root_id, drive_id, made) VALUES (v_cid, coalesce(p ->> 'path', ''), p ->> 'root_id', p ->> 'drive_id', false)
    ON CONFLICT (company_id, path) DO UPDATE SET root_id = excluded.root_id, drive_id = excluded.drive_id, made = false WHERE x.root_id <> excluded.root_id OR p -> 'again' = 'true'::jsonb;
    IF p -> 'made' = 'true'::jsonb THEN UPDATE public.tfai_store_folder SET made = true WHERE company_id = v_cid AND path = coalesce(p ->> 'path', '') AND drive_id = p ->> 'drive_id'; END IF;
    RETURN (SELECT jsonb_build_object('ok', true, 'result', jsonb_build_object('drive_id', x.drive_id, 'made', x.made)) FROM public.tfai_store_folder x WHERE x.company_id = v_cid AND x.path = coalesce(p ->> 'path', ''));
  ELSIF p_step = 'FOLDERS' THEN
    RETURN jsonb_build_object('ok', true, 'result', (SELECT coalesce(jsonb_object_agg(x.path, x.drive_id), '{}'::jsonb) FROM public.tfai_store_folder x WHERE x.company_id = v_cid AND x.made AND x.root_id = p ->> 'root_id' AND p -> 'paths' ? x.path));
  ELSIF p_step = 'UPLOAD' THEN
    SELECT * INTO u FROM public.tfai_upload x WHERE x.company_id = v_cid AND x.id = public.tfai_uuid(p ->> 'upload_id') AND x.state = 'OPEN';
    IF u.id IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = u.file_id;
    RETURN jsonb_build_object('ok', true, 'result', public.tfai_store_file_json(f) || jsonb_build_object('size', u.size_bytes, 'sha256', u.sha256));
  ELSIF p_step = 'PLAN' THEN  -- the number of a file is fixed before anything is sent
    IF coalesce(p ->> 'drive_id', '') !~ '^[A-Za-z0-9_-]{1,200}$' THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    UPDATE public.tfai_store_file SET drive_id = p ->> 'drive_id' WHERE company_id = v_cid AND id = p ->> 'file_id' AND drive_id IS NULL AND state = 'PLANNED';
    RETURN jsonb_build_object('ok', true, 'result', (SELECT to_jsonb(s.drive_id) FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = p ->> 'file_id'));
  ELSIF p_step = 'RECEIVED' THEN
    SELECT * INTO u FROM public.tfai_upload x WHERE x.company_id = v_cid AND x.id = public.tfai_uuid(p ->> 'upload_id') FOR UPDATE;
    IF u.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
    IF u.state <> 'OPEN' THEN RETURN jsonb_build_object('ok', true, 'result', jsonb_strip_nulls(jsonb_build_object('state', u.state, 'code', u.code, 'name', u.name))); END IF;
    RETURN jsonb_build_object('ok', true, 'result', public.tfai_store_received(u, m));
  ELSIF p_step = 'TICKET' THEN
    UPDATE public.tfai_store_ticket SET used_at = v_now WHERE ticket_sha256 = p ->> 'ticket_sha256' AND used_at IS NULL AND made_at > v_now - interval '1 minute' RETURNING * INTO t;
    IF NOT FOUND THEN RETURN '{"ok": true, "result": null}'; END IF;
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = t.of_company AND s.id = t.file_id AND s.state = 'READY' AND s.missing_at IS NULL;
    RETURN jsonb_build_object('ok', true, 'result', CASE WHEN f.id IS NOT NULL THEN public.tfai_store_file_json(f) END);
  ELSIF p_step IN ('LEAVE', 'LEAVE_DONE') THEN
    RETURN public.tfai_leave_step(p_step, p);
  ELSIF p_step = 'FILES' THEN  -- the files that a paper is put together from
    RETURN jsonb_build_object('ok', true, 'result', (SELECT coalesce(jsonb_agg(public.tfai_store_file_json(s)), '[]'::jsonb) FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.state = 'READY' AND s.missing_at IS NULL AND p -> 'file_ids' ? s.id));
  ELSIF p_step = 'CHECKED' THEN  -- found and the same, or missing
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = p ->> 'file_id' AND s.state = 'READY' FOR UPDATE;
    IF f.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
    IF jsonb_typeof(m) = 'object' AND m -> 'trashed' = 'false'::jsonb AND m ->> 'drive_id' = f.drive_id AND m ->> 'size' = f.size_bytes::text AND m ->> 'sha256' = f.sha256 THEN
      UPDATE public.tfai_store_file SET checked_at = v_now, missing_at = NULL, code = NULL WHERE company_id = v_cid AND id = f.id;
      PERFORM public.tfai_log_fault_over(v_cid, 'file:' || f.id);
      RETURN '{"ok": true, "result": "THERE"}';
    END IF;
    UPDATE public.tfai_store_file SET checked_at = v_now, missing_at = coalesce(missing_at, v_now), code = 'E-FILE-MISSING', tried_at = NULL WHERE company_id = v_cid AND id = f.id;
    PERFORM public.tfai_log_put(v_cid, 'FAULT', 'E-FILE-MISSING', 'SYSTEM', false, 'Original not available: ' || f.name || '. The figures stay; the file is looked for in the backup.', 'file:' || f.id, NULL, NULL);
    RETURN '{"ok": true, "result": "MISSING"}';
  ELSIF p_step = 'RECOVERED' THEN  -- another file with the same content takes the place of the missing one
    SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = p ->> 'file_id' AND s.state = 'READY' AND s.missing_at IS NOT NULL FOR UPDATE;
    IF f.id IS NULL OR m ->> 'sha256' IS DISTINCT FROM f.sha256 OR m ->> 'size' IS DISTINCT FROM f.size_bytes::text OR m -> 'trashed' IS DISTINCT FROM 'false'::jsonb OR coalesce(m ->> 'drive_id', '') !~ '^[A-Za-z0-9_-]{1,200}$' THEN RETURN '{"ok": false, "code": "E-STORE-META"}'; END IF;
    UPDATE public.tfai_store_file SET drive_id = m ->> 'drive_id', missing_at = NULL, checked_at = v_now, code = NULL WHERE company_id = v_cid AND id = f.id;
    PERFORM public.tfai_log_fault_over(v_cid, 'file:' || f.id);
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) VALUES (v_cid, NULL, 'SYSTEM', 'FILE_BACK', 'file:' || f.id, jsonb_build_object('name', left(f.name, 120)));
    RETURN '{"ok": true}';
  ELSIF p_step = 'TRASHED' THEN
    UPDATE public.tfai_store_trash SET done_at = v_now WHERE drive_id = p ->> 'drive_id';
    RETURN '{"ok": true}';
  ELSIF p_step = 'NEXT' THEN
    IF (public.tfai_store_drive('FILES')).id IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-store-next', 0));
    RETURN jsonb_build_object('ok', true, 'result', public.tfai_store_next(p));
  ELSIF p_step = 'BACKUP_NEXT' THEN  -- a new file, without its encrypted copy in the other account
    d := public.tfai_store_drive('BACKUP');
    IF d.id IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    SELECT s.* INTO f FROM public.tfai_store_file s LEFT JOIN public.tfai_store_copy k ON k.company_id = s.company_id AND k.file_id = s.id
     WHERE s.state = 'READY' AND s.missing_at IS NULL AND (k.file_id IS NULL OR ((k.copied_at IS NULL OR k.sha256 <> s.sha256 OR k.account_sha256 <> d.account_sha256) AND (k.tried_at IS NULL OR k.tried_at < v_now - interval '1 hour')))
     ORDER BY k.tries NULLS FIRST, s.made_at, s.id LIMIT 1;
    IF f.id IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    INSERT INTO public.tfai_store_copy AS k (company_id, file_id, sha256, account_sha256, tries, tried_at) VALUES (f.company_id, f.id, f.sha256, d.account_sha256, 1, v_now)
    ON CONFLICT (company_id, file_id) DO UPDATE SET sha256 = excluded.sha256, account_sha256 = excluded.account_sha256, drive_id = CASE WHEN k.account_sha256 = excluded.account_sha256 AND k.sha256 = excluded.sha256 THEN k.drive_id END, copied_at = NULL, tries = k.tries + 1, tried_at = v_now;
    RETURN jsonb_build_object('ok', true, 'result', public.tfai_store_file_json(f) || jsonb_build_object('copy_id', (SELECT k.drive_id FROM public.tfai_store_copy k WHERE k.company_id = f.company_id AND k.file_id = f.id)));
  ELSIF p_step = 'BACKUP_PLAN' THEN
    IF coalesce(p ->> 'drive_id', '') !~ '^[A-Za-z0-9_-]{1,200}$' THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    UPDATE public.tfai_store_copy SET drive_id = p ->> 'drive_id' WHERE company_id = v_cid AND file_id = p ->> 'file_id' AND drive_id IS NULL;
    RETURN jsonb_build_object('ok', true, 'result', (SELECT to_jsonb(k.drive_id) FROM public.tfai_store_copy k WHERE k.company_id = v_cid AND k.file_id = p ->> 'file_id'));
  ELSIF p_step = 'BACKUP_DONE' THEN
    UPDATE public.tfai_store_copy SET cipher_sha256 = p ->> 'cipher_sha256', key_mark = p ->> 'key_mark', copied_at = v_now WHERE company_id = v_cid AND file_id = p ->> 'file_id' AND drive_id = p ->> 'drive_id' AND sha256 = p ->> 'sha256'
       AND p ->> 'cipher_sha256' ~ '^[0-9a-f]{64}$' AND p ->> 'key_mark' ~ '^[0-9a-f]{16}$';
    IF NOT FOUND THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    RETURN '{"ok": true}';
  END IF;

  -- the answers of a job; a refusal of the rules of the intake is an answer, not a fault of the server
  v_agent := public.tfai_store_agent();
  BEGIN
    IF p_step = 'COPIED' THEN
      SELECT * INTO g FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = p ->> 'file_id' AND s.role = 'PROCESSED' FOR UPDATE;
      SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = g.origin AND s.state = 'READY';
      IF f.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
      v_code := coalesce(p ->> 'code', public.tfai_store_meta_fault(g, m), CASE WHEN m ->> 'sha256' <> f.sha256 OR (m ->> 'size')::bigint <> f.size_bytes THEN 'E-VERIFY-COPY-DIFFERS' END);
      IF v_code IS NOT NULL THEN
        UPDATE public.tfai_store_file SET code = left(v_code, 60) WHERE company_id = v_cid AND id = g.id;
        IF g.tries >= 5 THEN PERFORM public.tfai_log_put(v_cid, 'FAULT', 'E-STORE-COPY', 'SYSTEM', false, 'A file could not be taken over: ' || f.name || '.', 'file:' || f.id, NULL, NULL); END IF;
        RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('outcome', 'RETRY', 'code', v_code));
      END IF;
      SELECT jsonb_object_agg(r.role, r.root_version::text) INTO v_vers FROM public.tfai_drive_root r WHERE r.company_id = v_cid AND r.valid_to IS NULL AND r.role IN ('INBOX', 'PROCESSED');
      v := jsonb_build_object('mime_type', f.media_type, 'size', f.size_bytes::text, 'md5', f.md5, 'trashed', false, 'parent_count', 1, 'shared_drive', false);
      v := public.tfai_agent_source_register(v_agent, jsonb_build_object('company_id', v_cid, 'receipt_id', substr(g.id, 4)::uuid, 'name', f.name, 'root_versions', v_vers, 'm1_at', v_now, 'm2_at', v_now,
        'verifier_version', 'platform-store/1', 'release_digest', coalesce(p ->> 'release_digest', ''),
        'inbox', (SELECT jsonb_build_object('file_id', f.id, 'bytes_read', f.size_bytes::text, 'sha256', f.sha256, 'md5', f.md5, 'm1', x.seen, 'm2', x.seen)
                    FROM (SELECT v || jsonb_build_object('head_revision', f.revision, 'chain', jsonb_build_array('pi_' || public.tfai_store_place(v_cid), 'ph_' || public.tfai_store_place(v_cid), 'platform')) AS seen) x),
        'copy', (SELECT jsonb_build_object('file_id', g.id, 'bytes_read', m ->> 'size', 'sha256', m ->> 'sha256', 'md5', m ->> 'md5', 'm1', x.seen, 'm2', x.seen)
                   FROM (SELECT v || jsonb_build_object('head_revision', m ->> 'revision', 'chain', jsonb_build_array('pp_' || public.tfai_store_place(v_cid), 'ph_' || public.tfai_store_place(v_cid), 'platform')) AS seen) x)));
      IF v ->> 'outcome' IN ('REGISTERED', 'ALREADY_REGISTERED') THEN
        UPDATE public.tfai_store_file SET state = 'READY', revision = m ->> 'revision', size_bytes = (m ->> 'size')::bigint, sha256 = m ->> 'sha256', md5 = m ->> 'md5', checked_at = v_now, code = NULL, tries = 0, tried_at = NULL WHERE company_id = v_cid AND id = g.id;
        PERFORM public.tfai_log_fault_over(v_cid, 'file:' || f.id);
        IF NOT EXISTS (SELECT 1 FROM public.tfai_inbox_file i WHERE i.company_id = v_cid AND i.state = 'ACCEPTED' AND i.gone_at IS NULL AND NOT public.tfai_inbox_receipt(v_cid, i.file_id, i.revision)) THEN PERFORM public.tfai_inbox_order_reading(v_cid); END IF;
      ELSIF v ->> 'outcome' IS DISTINCT FROM 'RETRY' THEN  -- the same content is there already, or it was rejected: the copy is not needed
        UPDATE public.tfai_store_file SET state = 'REFUSED', code = left(coalesce(v ->> 'reason', 'E-STORE-' || (v ->> 'outcome')), 60), drive_id = NULL WHERE company_id = v_cid AND id = g.id;
        INSERT INTO public.tfai_store_trash (drive_id, asked_at) VALUES (g.drive_id, v_now) ON CONFLICT DO NOTHING;
      END IF;
      RETURN jsonb_build_object('ok', true, 'result', v);
    ELSIF p_step = 'READ' THEN
      SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = v_cid AND s.id = p ->> 'copy_file_id' AND s.role = 'PROCESSED' FOR UPDATE;
      IF f.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
      IF p ->> 'code' IS NOT NULL THEN
        UPDATE public.tfai_store_file SET code = left(p ->> 'code', 60) WHERE company_id = v_cid AND id = f.id;
        IF f.tries >= 5 THEN PERFORM public.tfai_log_put(v_cid, 'FAULT', 'E-STORE-READ', 'SYSTEM', false, 'The text of a file could not be read: ' || f.name || '.', 'file:' || f.id, NULL, NULL); END IF;
        RETURN '{"ok": true}';
      END IF;
      v := public.tfai_agent_parse_source(v_agent, p - 'code');
      UPDATE public.tfai_store_file SET tries = 0, tried_at = NULL, code = NULL WHERE company_id = v_cid AND id = f.id;
      RETURN jsonb_build_object('ok', true, 'result', v);
    ELSIF p_step = 'OUTPUT' THEN
      SELECT * INTO o FROM public.tfai_output q WHERE q.id = public.tfai_uuid(p ->> 'output_id') AND public.tfai_is_store(q.company_id);
      IF o.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
      v_code := p ->> 'code';
      IF v_code IS NULL THEN
        FOR t IN SELECT x FROM jsonb_array_elements(coalesce(p -> 'files', '[]'::jsonb)) x LOOP
          SELECT * INTO f FROM public.tfai_store_file s WHERE s.company_id = o.company_id AND s.id = t.x ->> 'file_id' AND s.origin = o.id::text FOR UPDATE;
          v_code := coalesce(v_code, CASE WHEN f.id IS NULL THEN 'E-OUTPUT-FILES' END, public.tfai_store_meta_fault(f, t.x -> 'meta'), CASE WHEN t.x -> 'meta' ->> 'sha256' IS DISTINCT FROM t.x ->> 'sha256' THEN 'E-OUTPUT-BYTES' END);
          EXIT WHEN v_code IS NOT NULL;
          UPDATE public.tfai_store_file SET state = 'READY', revision = t.x -> 'meta' ->> 'revision', size_bytes = (t.x -> 'meta' ->> 'size')::bigint, sha256 = t.x ->> 'sha256', md5 = t.x -> 'meta' ->> 'md5', checked_at = v_now, code = NULL WHERE company_id = f.company_id AND id = f.id;
          v_files := v_files || jsonb_build_object('format', t.x ->> 'format', 'file_id', f.id, 'name', f.name, 'size_bytes', (t.x -> 'meta' ->> 'size')::bigint, 'sha256', t.x ->> 'sha256',
            'folder_id', (SELECT q.folder_id FROM public.tfai_drive_folder q WHERE q.company_id = o.company_id AND q.path = o.folder));
        END LOOP;
      END IF;
      IF v_code IS NOT NULL THEN
        v := public.tfai_agent_desk_ack(v_agent, jsonb_build_object('output', jsonb_build_object('output_id', o.id, 'code', left(v_code, 60))));
        RETURN jsonb_build_object('ok', true, 'result', v);
      END IF;
      -- the version before goes into the archive of its year, here and in the records
      SELECT * INTO v_old FROM public.tfai_output q WHERE q.company_id = o.company_id AND q.report = o.report AND public.tfai_output_line(q) = public.tfai_output_line(o) AND q.variant = o.variant AND q.state = 'WRITTEN' AND q.id <> o.id ORDER BY q.version_no DESC LIMIT 1;
      IF v_old.id IS NOT NULL AND o.year_name <> '' AND o.folder NOT LIKE '90-Archive%' AND o.folder NOT LIKE 'Inbox/%' THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object('file_id', x ->> 'file_id', 'state', 'MOVED')), '[]'::jsonb) INTO v_archived FROM jsonb_array_elements(v_old.files) x;
      END IF;
      v := public.tfai_agent_desk_ack(v_agent, jsonb_build_object('output', jsonb_build_object('output_id', o.id, 'spec_sha256', p ->> 'spec_sha256', 'totals', p -> 'totals', 'files', v_files, 'archived', v_archived)));
      IF v ->> 'state' = 'WRITTEN' THEN UPDATE public.tfai_store_file s SET path = '90-Archive/' || o.year_name WHERE s.company_id = o.company_id AND s.id IN (SELECT x ->> 'file_id' FROM jsonb_array_elements(v_archived) x); END IF;
      RETURN jsonb_build_object('ok', true, 'result', v);
    END IF;
  EXCEPTION WHEN SQLSTATE 'TFA01' THEN
    IF p_step = 'OUTPUT' AND p ->> 'code' IS NULL THEN PERFORM public.tfai_output_failed(o.company_id, o.id, left(SQLERRM, 60)); END IF;
    RETURN jsonb_build_object('ok', false, 'code', left(SQLERRM, 80));
  END;
  RETURN '{"ok": false, "code": "E-INPUT"}';
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
