-- Step 3 of the next version (TFAI-DEC-NEXT-002): the people of a company, the change of its holder, what the administrator does.
--
--   cpa_add             the holder of an own company adds a CPA by name and Google address; the CPA works there at once and never holds it (R-016, R-164, R-204)
--   person_list         who has and had access to a company, since when, until when, who added and who ended it (R-014)
--   person_end          the holder ends the access of a CPA or of the user; an added CPA leaves; no data is touched (R-014)
--   holder_offer        the holder names the next one; holder_accept: the other person takes over (R-194)
--   holder_offer_end    the holder withdraws the offer, the other person declines it; holder_offer_list: the open offers of a person
--   cpa_admit           the administrator of the platform lets a CPA open companies of their own users, or ends that right (R-201, R-206)
--   cpa_list            the CPAs of this installation, for its administrator
--   account_suspend     a CPA account that only reads and exports, for the administrator (R-020)
--   platform_access_*   a CPA lets the administrator look at one company, read-only, for an hour, a day or a week (R-019, R-200)
--   company_mark_set    the mark "Development and test company", for the administrator of the platform (R-202)
--
-- All of them are done by a person in the web app, never by an AI. Executed by tfai_migrator; functions owned by tfai_svc.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_int_field(p jsonb, p_key text, p_min integer, p_max integer) RETURNS integer
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_intake_int(p -> p_key, p_min, p_max) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_key, 'min', p_min, 'max', p_max)); END IF;
  RETURN (p ->> p_key)::integer;
END
$fn$;

-- ---------------------------------------------------------------------------- 1. accounts of CPAs
-- the account of the CPA with this Google address, new when it is not known yet; an address belongs to one person of the installation
CREATE FUNCTION public.tfai_cpa_account_put(p_user bigint, p jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_gmail text := lower(btrim(coalesce(p ->> 'gmail', '')));
  v_key text := public.tfai_gmail_key(v_gmail);
  v_name text;
  v_id integer;
BEGIN
  IF v_key IS NULL OR length(v_gmail) > 120 THEN PERFORM public.tfai_refuse('E-CLIENT-GMAIL', '{"field": "gmail"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-clients', 0));  -- the addresses of users and CPAs are compared with each other
  SELECT a.user_id INTO v_id FROM public.tfai_cpa_account a WHERE a.gmail_key = v_key;
  IF FOUND THEN RETURN v_id; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.gmail_key = v_key)
     OR EXISTS (SELECT 1 FROM public.auth_user u WHERE u.username NOT LIKE 'client:%' AND v_key IN (public.tfai_gmail_key(u.username), public.tfai_gmail_key(u.email))) THEN
    PERFORM public.tfai_refuse('E-PERSON-GMAIL-TAKEN', '{"field": "gmail"}');
  END IF;
  v_name := public.tfai_note_text(p, 'name', 120);
  INSERT INTO public.auth_user (username, email, password, first_name, last_name, is_active, is_staff, is_superuser, date_joined)
  VALUES ('cpa:' || gen_random_uuid(), '', '!', v_name, '', true, false, false, clock_timestamp()) RETURNING id INTO v_id;
  INSERT INTO public.tfai_cpa_account (user_id, name, gmail, gmail_key, added_by_id, added_at) VALUES (v_id, v_name, v_gmail, v_key, p_user, public.tfai_clock());
  RETURN v_id;
END
$fn$;

-- the first sign-in of a CPA: this Google account belongs to the address that was entered. NULL: no CPA has this address.
CREATE FUNCTION public.tfai_cpa_link(p_subject_sha256 text, p_email text) RETURNS text
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_cpa_account;
  n public.tfai_connection;
BEGIN
  IF public.tfai_gmail_key(p_email) IS NULL THEN RETURN NULL; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-signin:' || p_subject_sha256, 0));
  SELECT * INTO a FROM public.tfai_cpa_account WHERE gmail_key = public.tfai_gmail_key(p_email) FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = a.user_id AND u.is_active) THEN RETURN 'E-SIGNIN-UNKNOWN'; END IF;
  SELECT * INTO n FROM public.tfai_connection WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256 ORDER BY revoked_at DESC NULLS FIRST LIMIT 1;
  IF n.id IS NOT NULL AND n.user_id <> a.user_id THEN RETURN 'E-CPA-BOUND'; END IF;
  IF n.id IS NULL AND EXISTS (SELECT 1 FROM public.tfai_connection x WHERE x.user_id = a.user_id AND x.provider = 'GOOGLE') THEN RETURN 'E-CPA-BOUND'; END IF;
  IF n.id IS NULL OR n.revoked_at IS NOT NULL THEN INSERT INTO public.tfai_connection (user_id, provider, subject_sha256) VALUES (a.user_id, 'GOOGLE', p_subject_sha256); END IF;
  UPDATE public.tfai_cpa_account SET linked_at = coalesce(linked_at, public.tfai_clock()) WHERE user_id = a.user_id;
  PERFORM public.tfai_audit(NULL::uuid, a.user_id, 'CPA_LINKED', 'user:' || a.user_id, '{}'::jsonb);
  RETURN 'LINKED';
END
$fn$;

CREATE FUNCTION public.tfai_cpa_json(p_user integer) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('user_id', a.user_id, 'name', a.name, 'gmail', a.gmail, 'added_at', a.added_at, 'signed_in', a.linked_at IS NOT NULL,
    'admitted', EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = a.user_id AND e.kind = 'COMPANY_CREATE' AND e.valid_until IS NULL),
    'suspended', public.tfai_account_suspended(a.user_id),
    'companies_held', (SELECT count(*) FROM public.tfai_company_holder h JOIN public.tfai_company c ON c.id = h.company_id AND c.workspace_state = 'ACTIVE' WHERE h.user_id = a.user_id AND h.valid_until IS NULL),
    'companies_added_to', (SELECT count(*) FROM public.tfai_membership m JOIN public.tfai_company c ON c.id = m.company_id AND c.kind = 'OWN' WHERE m.user_id = a.user_id AND m.status = 'ACTIVE'))
    FROM public.tfai_cpa_account a WHERE a.user_id = p_user
$fn$;

-- ---------------------------------------------------------------------------- 2. the people of a company
CREATE FUNCTION public.tfai_cpa_add_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id integer;
  v_member bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_holder_only(p_company, p_user);
  IF (SELECT c.kind FROM public.tfai_company c WHERE c.id = p_company) <> 'OWN' THEN PERFORM public.tfai_refuse('E-PERSON-ROLE', '{"rule": "COMPANY_OF_A_CPA"}'); END IF;
  v_id := public.tfai_cpa_account_put(p_user, p);
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = v_id AND u.is_active) OR public.tfai_account_suspended(v_id) THEN PERFORM public.tfai_refuse('E-PERSON-SUSPENDED', '{"field": "gmail"}'); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = p_company AND m.user_id = v_id AND m.status = 'ACTIVE') THEN
    PERFORM public.tfai_refuse('E-PERSON-PRESENT', '{"field": "gmail"}');
  END IF;
  INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance, granted_by_id) VALUES (p_company, v_id, 'CPA', 'ACTIVE', 'GMAIL_VERIFIED', p_user) RETURNING id INTO v_member;
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADDED', 'membership:' || v_member, jsonb_build_object('name', public.tfai_person_name(v_id)));
  RETURN jsonb_build_object('member_id', v_member, 'name', public.tfai_person_name(v_id), 'role', 'CPA');
END
$fn$;

CREATE FUNCTION public.tfai_person_list_do(p_company uuid, p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_holder integer := public.tfai_holder(p_company);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN jsonb_build_object('kind', (SELECT c.kind FROM public.tfai_company c WHERE c.id = p_company), 'you_hold', v_holder IS NOT DISTINCT FROM p_user::integer,
    'people', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('member_id', m.id, 'role', m.role, 'name', public.tfai_person_name(m.user_id),
                 'you', CASE WHEN m.user_id = p_user THEN true END, 'holder', CASE WHEN m.user_id = v_holder AND m.status = 'ACTIVE' THEN true END,
                 'gmail', CASE WHEN v_holder = p_user THEN coalesce((SELECT a.gmail FROM public.tfai_cpa_account a WHERE a.user_id = m.user_id),
                                                                    (SELECT k.gmail FROM public.tfai_client k WHERE k.company_id = p_company AND k.user_id = m.user_id)) END,
                 'since', m.created_at, 'added_by', CASE WHEN m.granted_by_id <> m.user_id THEN public.tfai_person_name(m.granted_by_id) END, 'until', m.revoked_at,
                 'ended_by', CASE WHEN m.status = 'REVOKED' THEN public.tfai_person_name(m.revoked_by_id) END)) ORDER BY m.status, m.id), '[]'::jsonb)
                 FROM public.tfai_membership m WHERE m.company_id = p_company),
    'holders', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', public.tfai_person_name(h.user_id), 'since', h.valid_from, 'until', h.valid_until,
                 'named_by', CASE WHEN h.named_by_id <> h.user_id THEN public.tfai_person_name(h.named_by_id) END)) ORDER BY h.valid_from, h.valid_until NULLS LAST), '[]'::jsonb)
                 FROM public.tfai_company_holder h WHERE h.company_id = p_company));
END
$fn$;

CREATE FUNCTION public.tfai_person_end_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m public.tfai_membership;
  v_no bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  v_no := public.tfai_int_field(p, 'member_id', 1, 2147483647);
  PERFORM 1 FROM public.tfai_company c WHERE c.id = p_company FOR UPDATE;
  SELECT * INTO m FROM public.tfai_membership x WHERE x.company_id = p_company AND x.id = v_no AND x.status = 'ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "member_id"}'); END IF;
  IF m.user_id <> p_user AND m.granted_by_id IS DISTINCT FROM p_user::integer THEN PERFORM public.tfai_holder_only(p_company, p_user); END IF;
  IF m.user_id = public.tfai_holder(p_company) THEN PERFORM public.tfai_refuse('E-HOLDER-LEAVE', '{"field": "member_id"}'); END IF;  -- first another person takes over
  IF m.role = 'CLIENT' THEN
    PERFORM public.tfai_client_set_do(p_company, p_user, '{"gmail": ""}');
  ELSE
    UPDATE public.tfai_membership SET status = 'REVOKED', revoked_at = clock_timestamp(), revoked_by_id = p_user WHERE id = m.id;
    PERFORM public.tfai_audit(p_company, p_user, 'PERSON_ENDED', 'membership:' || m.id, jsonb_build_object('role', m.role, 'name', public.tfai_person_name(m.user_id), 'left', m.user_id = p_user));
  END IF;
  RETURN jsonb_build_object('member_id', m.id, 'ended', true);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. the change of the holder: one names, the other accepts
CREATE FUNCTION public.tfai_may_hold(p_kind text, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = p_user AND u.is_active) AND NOT public.tfai_account_suspended(p_user) AND NOT public.tfai_is_client(p_user)
     AND CASE p_kind WHEN 'CPA' THEN public.tfai_may_open(p_user) IS NOT DISTINCT FROM 'CPA' ELSE NOT public.tfai_is_cpa_account(p_user) END
$fn$;

CREATE FUNCTION public.tfai_holder_offer_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text;
  v_key text := public.tfai_gmail_key(p ->> 'gmail');
  v_to integer;
  v_id uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  SELECT c.kind INTO v_kind FROM public.tfai_company c WHERE c.id = p_company FOR UPDATE;
  PERFORM public.tfai_holder_only(p_company, p_user);
  IF v_key IS NULL THEN PERFORM public.tfai_refuse('E-CLIENT-GMAIL', '{"field": "gmail"}'); END IF;
  SELECT coalesce((SELECT a.user_id FROM public.tfai_cpa_account a WHERE a.gmail_key = v_key),
                  (SELECT min(u.id) FROM public.auth_user u WHERE u.username NOT LIKE 'client:%' AND v_key IN (public.tfai_gmail_key(u.username), public.tfai_gmail_key(u.email)))) INTO v_to;
  IF v_to IS NULL OR v_to = p_user OR NOT public.tfai_may_hold(v_kind, v_to) THEN PERFORM public.tfai_refuse('E-HOLDER-PERSON', '{"field": "gmail"}'); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_holder_offer o WHERE o.company_id = p_company AND o.state = 'OPEN') THEN PERFORM public.tfai_refuse('E-HOLDER-OFFER-OPEN', '{"field": "gmail"}'); END IF;
  INSERT INTO public.tfai_holder_offer (company_id, user_id, offered_by_id, offered_at) VALUES (p_company, v_to, p_user, public.tfai_clock()) RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'HOLDER_NAMED', 'holder_offer:' || v_id, jsonb_build_object('name', public.tfai_person_name(v_to)));
  RETURN jsonb_build_object('offer_id', v_id, 'name', public.tfai_person_name(v_to));
END
$fn$;

CREATE FUNCTION public.tfai_holder_accept_do(p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_holder_offer;
  c public.tfai_company;
  v_now timestamptz := public.tfai_clock();
  v_role text;
  v_old integer;
  v_request uuid;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  SELECT * INTO o FROM public.tfai_holder_offer x WHERE x.id = public.tfai_uuid(p ->> 'offer_id') AND x.user_id = p_user;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "offer_id"}'); END IF;
  SELECT * INTO c FROM public.tfai_company x WHERE x.id = o.company_id FOR UPDATE;  -- a deletion that is being carried out ends first, or it finds another holder
  SELECT * INTO o FROM public.tfai_holder_offer x WHERE x.company_id = c.id AND x.id = o.id FOR UPDATE;
  v_old := public.tfai_holder(c.id);
  IF o.state IS DISTINCT FROM 'OPEN' OR c.workspace_state <> 'ACTIVE' OR v_old IS DISTINCT FROM o.offered_by_id THEN PERFORM public.tfai_refuse('E-HOLDER-OFFER-CLOSED', '{"field": "offer_id"}'); END IF;
  IF c.archived_at IS NOT NULL THEN RAISE EXCEPTION 'E-COMPANY-ARCHIVED' USING ERRCODE = 'TFA01'; END IF;
  IF NOT public.tfai_may_hold(c.kind, p_user) THEN PERFORM public.tfai_refuse('E-HOLDER-PERSON', '{"field": "offer_id"}'); END IF;
  v_role := public.tfai_lead_role(c.id);
  -- the right of the former holder ends now: an open request to reset, archive or delete is void, also on a page that is still open
  FOR v_request IN UPDATE public.tfai_reset_request r SET state = 'CANCELLED', closed_at = v_now,
           detail = r.detail || jsonb_build_object('code', 'E-RESET-HOLDER-CHANGED', 'reason', 'another person took over this company')
     WHERE r.subject_company = c.id AND r.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED') RETURNING r.request_id LOOP
    PERFORM public.tfai_audit(c.id, p_user, 'RESET_ABORTED', 'reset_request:' || v_request, jsonb_build_object('code', 'E-RESET-HOLDER-CHANGED'));
  END LOOP;
  UPDATE public.tfai_platform_access SET ended_at = v_now, ended_by_id = p_user WHERE company_id = c.id AND ended_at IS NULL AND ends_at > v_now;
  UPDATE public.tfai_holder_offer SET state = 'ACCEPTED', closed_at = v_now WHERE company_id = c.id AND id = o.id;
  UPDATE public.tfai_company_holder SET valid_until = greatest(v_now, valid_from) WHERE company_id = c.id AND valid_until IS NULL;
  INSERT INTO public.tfai_company_holder (company_id, user_id, valid_from, named_by_id, accepted_by_id) VALUES (c.id, p_user, v_now, o.offered_by_id, p_user);
  IF c.kind = 'CPA' THEN  -- a company of a CPA has one CPA: the access of the former one ends with the change
    UPDATE public.tfai_membership SET status = 'REVOKED', revoked_at = clock_timestamp(), revoked_by_id = p_user WHERE company_id = c.id AND user_id = v_old AND status = 'ACTIVE';
  END IF;
  UPDATE public.tfai_membership SET role = v_role WHERE company_id = c.id AND user_id = p_user AND status = 'ACTIVE' AND role <> v_role;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = c.id AND m.user_id = p_user AND m.status = 'ACTIVE') THEN
    INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance, granted_by_id)
    VALUES (c.id, p_user, v_role, 'ACTIVE', 'GMAIL_VERIFIED', o.offered_by_id);
  END IF;
  PERFORM public.tfai_audit(c.id, p_user, 'HOLDER_CHANGED', 'holder_offer:' || o.id, jsonb_build_object('from', public.tfai_person_name(v_old), 'to', public.tfai_person_name(p_user)));
  RETURN jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'holder', true, 'role', v_role);
END
$fn$;

CREATE FUNCTION public.tfai_holder_offer_end_do(p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_holder_offer;
  v_state text;
  v_block text;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  SELECT * INTO o FROM public.tfai_holder_offer x WHERE x.id = public.tfai_uuid(p ->> 'offer_id') AND p_user IN (x.user_id, x.offered_by_id);
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "offer_id"}'); END IF;
  PERFORM 1 FROM public.tfai_company c WHERE c.id = o.company_id FOR UPDATE;
  v_block := public.tfai_company_write_block(o.company_id);  -- nothing of the company changes between its backup and its deletion
  IF v_block IS NOT NULL THEN RAISE EXCEPTION '%', v_block USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO o FROM public.tfai_holder_offer x WHERE x.company_id = o.company_id AND x.id = o.id FOR UPDATE;
  IF o.state <> 'OPEN' THEN PERFORM public.tfai_refuse('E-HOLDER-OFFER-CLOSED', '{"field": "offer_id"}'); END IF;
  v_state := CASE WHEN o.offered_by_id = p_user THEN 'WITHDRAWN' ELSE 'DECLINED' END;
  UPDATE public.tfai_holder_offer SET state = v_state, closed_at = public.tfai_clock() WHERE company_id = o.company_id AND id = o.id;
  PERFORM public.tfai_audit(o.company_id, p_user, 'HOLDER_OFFER_ENDED', 'holder_offer:' || o.id, jsonb_build_object('state', v_state));
  RETURN jsonb_build_object('offer_id', o.id, 'state', v_state);
END
$fn$;

CREATE FUNCTION public.tfai_holder_offer_list_do(p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN jsonb_build_object('offers', (SELECT coalesce(jsonb_agg(jsonb_build_object('offer_id', o.id, 'company_id', o.company_id, 'legal_name', c.legal_name, 'offered_at', o.offered_at, 'to_you', o.user_id = p_user,
      'from', public.tfai_person_name(o.offered_by_id), 'to', public.tfai_person_name(o.user_id)) ORDER BY o.offered_at, o.id), '[]'::jsonb)
    FROM public.tfai_holder_offer o JOIN public.tfai_company c ON c.id = o.company_id AND c.workspace_state = 'ACTIVE' WHERE o.state = 'OPEN' AND p_user IN (o.user_id, o.offered_by_id)));
END
$fn$;

-- ---------------------------------------------------------------------------- 4. the administrator
CREATE FUNCTION public.tfai_cpa_admit_do(p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id integer;
  v_on boolean;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF p ? 'active' AND jsonb_typeof(p -> 'active') <> 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "active"}'); END IF;
  v_on := coalesce((p ->> 'active')::boolean, true);
  IF v_on THEN v_id := public.tfai_cpa_account_put(p_user, p);
  ELSE SELECT a.user_id INTO v_id FROM public.tfai_cpa_account a WHERE a.gmail_key = public.tfai_gmail_key(p ->> 'gmail'); END IF;
  IF v_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "gmail"}'); END IF;
  PERFORM 1 FROM public.tfai_cpa_account a WHERE a.user_id = v_id FOR UPDATE;
  IF v_on AND NOT EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = v_id AND e.kind = 'COMPANY_CREATE' AND e.valid_until IS NULL) THEN
    INSERT INTO public.tfai_entitlement (user_id, kind, granted_by_id) VALUES (v_id, 'COMPANY_CREATE', p_user);
    PERFORM public.tfai_audit(NULL::uuid, p_user, 'CPA_ADMITTED', 'user:' || v_id, jsonb_build_object('name', public.tfai_person_name(v_id)));
  ELSIF NOT v_on THEN
    UPDATE public.tfai_entitlement SET valid_until = clock_timestamp() WHERE user_id = v_id AND kind = 'COMPANY_CREATE' AND valid_until IS NULL;
    IF FOUND THEN PERFORM public.tfai_audit(NULL::uuid, p_user, 'CPA_ADMISSION_ENDED', 'user:' || v_id, jsonb_build_object('name', public.tfai_person_name(v_id))); END IF;
  END IF;
  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));
END
$fn$;

CREATE FUNCTION public.tfai_cpa_list_do(p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_administrator_only(p_user, false);
  RETURN jsonb_build_object('edition', public.tfai_edition(), 'cpas', (SELECT coalesce(jsonb_agg(public.tfai_cpa_json(a.user_id) ORDER BY a.name, a.user_id), '[]'::jsonb) FROM public.tfai_cpa_account a));
END
$fn$;

CREATE FUNCTION public.tfai_account_suspend_do(p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id integer;
  v_reason text;
  v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, false);
  v_id := public.tfai_int_field(p, 'user_id', 1, 2147483647);
  v_reason := public.tfai_note_text(p, 'reason', 400);
  IF jsonb_typeof(p -> 'suspended') IS DISTINCT FROM 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "suspended"}'); END IF;
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
  PERFORM 1 FROM public.tfai_cpa_account a WHERE a.user_id = v_id FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "user_id"}'); END IF;
  IF (p ->> 'suspended')::boolean = public.tfai_account_suspended(v_id) THEN PERFORM public.tfai_refuse('E-INPUT-NOCHANGE', '{"field": "suspended"}'); END IF;
  IF (p ->> 'suspended')::boolean THEN
    INSERT INTO public.tfai_account_suspension (user_id, reason, suspended_at, suspended_by_id) VALUES (v_id, v_reason, v_now, p_user);
  ELSE
    UPDATE public.tfai_account_suspension SET ended_at = v_now, ended_by_id = p_user WHERE user_id = v_id AND ended_at IS NULL;
  END IF;
  PERFORM public.tfai_audit(NULL::uuid, p_user, CASE WHEN (p ->> 'suspended')::boolean THEN 'ACCOUNT_SUSPENDED' ELSE 'ACCOUNT_REOPENED' END, 'user:' || v_id,
                            jsonb_build_object('name', public.tfai_person_name(v_id), 'reason', v_reason));
  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));
END
$fn$;

CREATE FUNCTION public.tfai_company_mark_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF jsonb_typeof(p -> 'marked') IS DISTINCT FROM 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "marked"}'); END IF;
  UPDATE public.tfai_company SET test_mark = (p ->> 'marked')::boolean WHERE id = p_company AND kind = 'OWN' AND test_mark <> (p ->> 'marked')::boolean;
  -- only the administrator sees the mark: the entry stands in the log of the installation, not in that of the company
  IF FOUND THEN PERFORM public.tfai_audit(NULL::uuid, p_user, 'COMPANY_MARK_SET', 'company:' || p_company,
                                          jsonb_build_object('marked', p -> 'marked', 'name', (SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company))); END IF;
  RETURN jsonb_build_object('company_id', p_company, 'marked', (SELECT c.test_mark FROM public.tfai_company c WHERE c.id = p_company));
END
$fn$;

-- ---------------------------------------------------------------------------- 5. a CPA lets the administrator look at one company
CREATE FUNCTION public.tfai_platform_access_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_hours integer;
  v_reason text;
  v_now timestamptz := public.tfai_clock();
  v_id uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF public.tfai_edition() <> 'PLATFORM' THEN PERFORM public.tfai_refuse('E-EDITION', '{"rule": "PLATFORM"}'); END IF;
  PERFORM 1 FROM public.tfai_company c WHERE c.id = p_company FOR UPDATE;
  PERFORM public.tfai_holder_only(p_company, p_user);
  IF (SELECT c.kind FROM public.tfai_company c WHERE c.id = p_company) <> 'CPA' THEN PERFORM public.tfai_refuse('E-COMPANY-KIND', '{"allowed": ["CPA"]}'); END IF;
  v_hours := CASE WHEN p ? 'hours' THEN public.tfai_int_field(p, 'hours', 1, 168) ELSE 24 END;
  v_reason := public.tfai_note_text(p, 'reason', 400);
  IF v_hours NOT IN (1, 24, 168) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "hours", "allowed": [1, 24, 168]}'); END IF;
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_platform_access a WHERE a.company_id = p_company AND a.ended_at IS NULL AND a.ends_at > v_now) THEN PERFORM public.tfai_refuse('E-ACCESS-OPEN', '{"field": "hours"}'); END IF;
  INSERT INTO public.tfai_platform_access (company_id, given_by_id, given_at, hours, reason, ends_at) VALUES (p_company, p_user, v_now, v_hours, v_reason, v_now + v_hours * interval '1 hour') RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'PLATFORM_ACCESS_GIVEN', 'platform_access:' || v_id, jsonb_build_object('hours', v_hours, 'reason', v_reason));
  RETURN jsonb_build_object('access_id', v_id, 'ends_at', v_now + v_hours * interval '1 hour');
END
$fn$;

CREATE FUNCTION public.tfai_platform_access_end_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_holder_only(p_company, p_user);
  UPDATE public.tfai_platform_access SET ended_at = v_now, ended_by_id = p_user WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'access_id') AND ended_at IS NULL AND ends_at > v_now;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "access_id"}'); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'PLATFORM_ACCESS_ENDED', 'platform_access:' || (p ->> 'access_id'), '{}'::jsonb);
  RETURN jsonb_build_object('access_id', p -> 'access_id', 'ended_at', v_now);
END
$fn$;

-- for the CPA: what was given in the companies the CPA holds, and what the administrator looked at; for the administrator: what is open now
CREATE FUNCTION public.tfai_platform_access_list_do(p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN jsonb_build_object(
    'given', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('access_id', a.id, 'company_id', a.company_id, 'legal_name', c.legal_name, 'given_at', a.given_at, 'hours', a.hours, 'reason', a.reason,
                 'ends_at', a.ends_at, 'ended_at', a.ended_at, 'open', a.ended_at IS NULL AND a.ends_at > v_now, 'given_by', public.tfai_person_name(a.given_by_id),
                 'views', (SELECT coalesce(jsonb_agg(jsonb_build_object('at', w.seen_at, 'by', public.tfai_person_name(w.user_id), 'what', to_jsonb(w.tools)) ORDER BY w.seen_at DESC, w.call_no DESC), '[]'::jsonb)
                             FROM (SELECT * FROM public.tfai_platform_view x WHERE x.company_id = a.company_id AND x.access_id = a.id ORDER BY x.seen_at DESC, x.call_no DESC LIMIT 200) w))) ORDER BY a.given_at DESC, a.id), '[]'::jsonb)
                FROM public.tfai_platform_access a JOIN public.tfai_company c ON c.id = a.company_id AND c.workspace_state = 'ACTIVE' WHERE public.tfai_holder(a.company_id) = p_user),
    'open', CASE WHEN public.tfai_is_administrator(p_user) THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('access_id', a.id, 'company_id', a.company_id, 'legal_name', c.legal_name, 'ends_at', a.ends_at, 'reason', a.reason,
                 'given_by', public.tfai_person_name(a.given_by_id)) ORDER BY a.ends_at, a.id), '[]'::jsonb)
                FROM public.tfai_platform_access a JOIN public.tfai_company c ON c.id = a.company_id AND c.workspace_state = 'ACTIVE' WHERE a.ended_at IS NULL AND a.ends_at > v_now) ELSE '[]'::jsonb END);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. what a person has, for the list of the companies and for a refusal
CREATE FUNCTION public.tfai_company_facts(p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_admin boolean := public.tfai_is_administrator(p_user);
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN jsonb_build_object('account', CASE WHEN public.tfai_is_client(p_user) THEN '{}'::jsonb ELSE jsonb_strip_nulls(jsonb_build_object('may_open', public.tfai_may_open(p_user), 'administrator', v_admin,
      'edition', public.tfai_edition(), 'suspended', CASE WHEN public.tfai_account_suspended(p_user) THEN true END)) END,
    'companies', (SELECT coalesce(jsonb_object_agg(c.id, jsonb_strip_nulls(jsonb_build_object('kind', c.kind, 'holder', CASE WHEN m.role <> 'CLIENT' THEN coalesce(public.tfai_holder(c.id) = p_user, false) END,
      'cpa_does', CASE WHEN public.tfai_cpa_does(c.id, p_user) THEN true END, 'test_company', CASE WHEN v_admin AND c.test_mark THEN true END))), '{}'::jsonb)
      FROM public.tfai_membership m JOIN public.tfai_company c ON c.id = m.company_id WHERE m.user_id = p_user AND m.status = 'ACTIVE'));
END
$fn$;

-- the person had access to this company until it was ended: only then a refusal says so
CREATE FUNCTION public.tfai_access_ended(p_company text, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = public.tfai_uuid(p_company) AND m.user_id = p_user AND m.status = 'REVOKED')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = public.tfai_uuid(p_company) AND m.user_id = p_user AND m.status = 'ACTIVE')
$fn$;

-- A call named a company this person does not have. The refusal names the companies the person has, so that a program can go on with the right one; it is the same whether
-- the company that was named exists or not.
CREATE FUNCTION public.tfai_own_companies(p_named text, p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_admin boolean := public.tfai_is_administrator(p_user);
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN jsonb_build_object('companies', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'code', public.tfai_company_code(c.id),
                                                    'test_company', CASE WHEN v_admin AND c.test_mark THEN true END)) ORDER BY c.legal_name, c.id), '[]'::jsonb)
            FROM public.tfai_membership m JOIN public.tfai_company c ON c.id = m.company_id AND c.workspace_state = 'ACTIVE' AND c.archived_at IS NULL AND c.purpose IS DISTINCT FROM 'RECOVERY_DRILL'
           WHERE m.user_id = p_user AND m.status = 'ACTIVE'))
    || CASE WHEN public.tfai_access_ended(p_named, p_user) THEN '{"reason": "ACCESS_ENDED"}'::jsonb ELSE '{}'::jsonb END;
END
$fn$;

-- the answer to the person who opened a company; the short code comes with it when the person gave one
CREATE FUNCTION public.tfai_company_opened(p_company uuid, p_code text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_uid bigint := public.tfai_ctx_user_id();
BEGIN
  PERFORM public.tfai_call_guard(NULL, v_uid);
  -- the context of this call names no company yet: only the one that this person opened in this transaction is answered for
  IF NOT EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = p_company AND c.created_by_id = v_uid AND c.created_at >= transaction_timestamp()) THEN
    RAISE EXCEPTION 'E-CALL-CONTEXT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_holder_only(p_company, v_uid);
  IF p_code IS NOT NULL THEN
    PERFORM public.tfai_company_code_set(p_company, v_uid, upper(btrim(p_code)));
  END IF;
  RETURN (SELECT jsonb_build_object('company_id', c.id, 'role', public.tfai_lead_role(c.id), 'workspace_state', c.workspace_state, 'kind', c.kind, 'holder', true, 'code', public.tfai_company_code(c.id))
            FROM public.tfai_company c WHERE c.id = p_company);
END
$fn$;

-- the functions of a reset, an archive and a deletion ask here first, also when they are called without the tool: the answer names the reason, and the attempt stays in the log
CREATE FUNCTION public.tfai_reset_refused(p_subject text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_ctx_user_id();
  v_raw text := current_setting('app.company_id', true);
  v_code text := CASE WHEN public.tfai_ctx_company_id() IS NULL THEN 'E-NOT-FOUND' ELSE public.tfai_holder_refusal(public.tfai_ctx_company_id(), v_uid) END;
  v_more jsonb := '{}'::jsonb;
BEGIN
  IF v_code IS NULL THEN RETURN NULL; END IF;
  IF v_code = 'E-NOT-FOUND' AND public.tfai_access_ended(v_raw, v_uid) THEN v_more := '{"reason": "ACCESS_ENDED"}'; END IF;
  IF v_uid IS NOT NULL THEN PERFORM public.tfai_deny('DENY_RESET', coalesce(p_subject, 'company:' || left(v_raw, 64)), v_code, v_more); END IF;
  RETURN jsonb_build_object('ok', false, 'code', v_code) || v_more;
END
$fn$;

-- ---------------------------------------------------------------------------- 7. the tools
CREATE FUNCTION public.tfai_tool_cpa_add(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_MEMBERSHIP'); RETURN public.tfai_cpa_add_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_person_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_person_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_person_end(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_MEMBERSHIP'); RETURN public.tfai_person_end_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_holder_offer(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_MEMBERSHIP'); RETURN public.tfai_holder_offer_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_holder_accept(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_holder_accept_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_holder_offer_end(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_holder_offer_end_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_holder_offer_list(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_holder_offer_list_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_cpa_admit(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_cpa_admit_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_cpa_list(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_cpa_list_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_account_suspend(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_account_suspend_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_company_mark_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_SETTINGS'); RETURN public.tfai_company_mark_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_platform_access_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_MEMBERSHIP'); RETURN public.tfai_platform_access_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_platform_access_end(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $fn$ BEGIN PERFORM public.tfai_require('MANAGE_MEMBERSHIP'); RETURN public.tfai_platform_access_end_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_platform_access_list(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_platform_access_list_do(public.tfai_ctx_user_id()) $fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
