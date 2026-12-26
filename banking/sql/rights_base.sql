-- Step 3 of the next version (TFAI-DEC-NEXT-002; TFAI-NVR-002 OD-120, OD-164 to OD-167; requirements R-010, R-011, R-013, R-014, R-016 to R-020, R-023, R-025 to R-027, R-149, R-164, R-194, R-200 to R-207): who may do what.
-- Schema head 66.
--
--   tfai_installation          the edition of this installation: PLATFORM, OWNER or CPA, set on the command line only; without a value it is OWNER, the most restricted
--   tfai_company.kind          an own company (OWN) or a company of a CPA (CPA); the database takes only the kinds the edition allows, and the kind never changes
--   tfai_company.test_mark     the mark "Development and test company"; only on the platform, and it changes no right
--   tfai_administrator         the right to administer the installation; it opens no company
--   tfai_company_holder        who holds a company: the one person who may reset, archive or delete it
--   tfai_holder_offer          the holder named the next one, who has not accepted yet
--   tfai_cpa_account           name and Google address of a CPA
--   tfai_account_suspension    a suspended account reads and exports, nothing else
--   tfai_platform_access/_view a CPA lets the administrator look at one company for a limited time, and what was looked at
--
-- Nothing here is chosen in the web app or guessed from a name. Executed by tfai_migrator; functions owned by tfai_svc.

-- ---------------------------------------------------------------------------- 1. tables
ALTER TABLE public.tfai_company ADD COLUMN kind text NOT NULL DEFAULT 'OWN' CONSTRAINT tfai_company_kind CHECK (kind IN ('OWN', 'CPA'));
ALTER TABLE public.tfai_company ADD COLUMN test_mark boolean NOT NULL DEFAULT false;
ALTER TABLE public.tfai_company ADD CONSTRAINT tfai_company_test_mark CHECK (NOT test_mark OR kind = 'OWN');

CREATE TABLE public.tfai_installation (
  id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  edition text NOT NULL CHECK (edition IN ('PLATFORM', 'OWNER', 'CPA')),
  set_by text NOT NULL CHECK (length(btrim(set_by)) BETWEEN 1 AND 200),
  set_at timestamptz NOT NULL
);
CREATE TABLE public.tfai_administrator (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id integer NOT NULL REFERENCES public.auth_user (id),
  valid_from timestamptz NOT NULL,
  valid_until timestamptz CHECK (valid_until >= valid_from),
  given_by text NOT NULL CHECK (length(btrim(given_by)) BETWEEN 1 AND 200)
);
CREATE UNIQUE INDEX tfai_administrator_one ON public.tfai_administrator ((true)) WHERE valid_until IS NULL;
CREATE TABLE public.tfai_company_holder (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id integer NOT NULL REFERENCES public.auth_user (id),
  valid_from timestamptz NOT NULL,
  valid_until timestamptz,
  named_by_id integer REFERENCES public.auth_user (id),     -- who named this holder: the one before, or the person who opened the company
  accepted_by_id integer REFERENCES public.auth_user (id),  -- the holder; empty only for a company from before this table
  PRIMARY KEY (company_id, id)
);
CREATE UNIQUE INDEX tfai_company_holder_one ON public.tfai_company_holder (company_id) WHERE valid_until IS NULL;
CREATE INDEX tfai_company_holder_user ON public.tfai_company_holder (user_id) WHERE valid_until IS NULL;
CREATE TABLE public.tfai_holder_offer (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE,
  user_id integer NOT NULL REFERENCES public.auth_user (id),
  offered_by_id integer NOT NULL REFERENCES public.auth_user (id),
  offered_at timestamptz NOT NULL,
  state text NOT NULL DEFAULT 'OPEN' CHECK (state IN ('OPEN', 'ACCEPTED', 'DECLINED', 'WITHDRAWN')),
  closed_at timestamptz,
  PRIMARY KEY (company_id, id),
  CHECK ((state = 'OPEN') = (closed_at IS NULL)),
  CHECK (user_id <> offered_by_id)
);
CREATE UNIQUE INDEX tfai_holder_offer_one ON public.tfai_holder_offer (company_id) WHERE state = 'OPEN';
CREATE TABLE public.tfai_cpa_account (
  user_id integer PRIMARY KEY REFERENCES public.auth_user (id),
  name text NOT NULL CHECK (name = btrim(name) AND length(name) BETWEEN 1 AND 120),
  gmail text NOT NULL CHECK (length(gmail) <= 120),
  gmail_key text NOT NULL UNIQUE,
  added_by_id integer NOT NULL REFERENCES public.auth_user (id),
  added_at timestamptz NOT NULL,
  linked_at timestamptz
);
CREATE TABLE public.tfai_account_suspension (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id integer NOT NULL REFERENCES public.auth_user (id),
  reason text NOT NULL CHECK (length(reason) BETWEEN 3 AND 400),
  suspended_at timestamptz NOT NULL,
  suspended_by_id integer NOT NULL REFERENCES public.auth_user (id),
  ended_at timestamptz,
  ended_by_id integer REFERENCES public.auth_user (id),
  CHECK ((ended_at IS NULL) = (ended_by_id IS NULL))
);
CREATE UNIQUE INDEX tfai_account_suspension_one ON public.tfai_account_suspension (user_id) WHERE ended_at IS NULL;
CREATE TABLE public.tfai_platform_access (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  given_by_id integer NOT NULL REFERENCES public.auth_user (id),
  given_at timestamptz NOT NULL,
  hours integer NOT NULL CHECK (hours IN (1, 24, 168)),
  reason text NOT NULL CHECK (length(reason) BETWEEN 3 AND 400),
  ends_at timestamptz NOT NULL,
  ended_at timestamptz,
  ended_by_id integer REFERENCES public.auth_user (id),
  PRIMARY KEY (company_id, id),
  CHECK (ends_at = given_at + hours * interval '1 hour'),
  CHECK ((ended_at IS NULL) = (ended_by_id IS NULL))
);
CREATE TABLE public.tfai_platform_view (
  company_id uuid NOT NULL,
  access_id uuid NOT NULL,
  call_no bigint NOT NULL,  -- one page is one call: its reads stand in one row
  user_id integer NOT NULL REFERENCES public.auth_user (id),
  seen_at timestamptz NOT NULL,
  tools text[] NOT NULL CHECK (cardinality(tools) BETWEEN 1 AND 60),
  PRIMARY KEY (company_id, access_id, call_no),
  FOREIGN KEY (company_id, access_id) REFERENCES public.tfai_platform_access (company_id, id)
);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_installation', 'tfai_administrator', 'tfai_company_holder', 'tfai_holder_offer', 'tfai_cpa_account', 'tfai_account_suspension', 'tfai_platform_access',
                           'tfai_platform_view'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    IF t IN ('tfai_company_holder', 'tfai_holder_offer', 'tfai_platform_access', 'tfai_platform_view') THEN
      EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the deletion of the company only
    END IF;
    INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES (t, 'BUSINESS_HISTORY', NULL);
  END LOOP;
END
$rls$;
GRANT UPDATE (edition, set_by, set_at) ON public.tfai_installation TO tfai_svc;
GRANT UPDATE (valid_until) ON public.tfai_administrator TO tfai_svc;
GRANT UPDATE (valid_until) ON public.tfai_company_holder TO tfai_svc;
GRANT UPDATE (state, closed_at) ON public.tfai_holder_offer TO tfai_svc;
GRANT UPDATE (linked_at) ON public.tfai_cpa_account TO tfai_svc;
GRANT UPDATE (ended_at, ended_by_id) ON public.tfai_account_suspension TO tfai_svc;
GRANT UPDATE (ended_at, ended_by_id) ON public.tfai_platform_access TO tfai_svc;
GRANT UPDATE (tools) ON public.tfai_platform_view TO tfai_svc;
-- the right to open companies is given to a CPA by the administrator, and it ends without vanishing
CREATE POLICY entitlement_svc_insert ON public.tfai_entitlement FOR INSERT TO tfai_svc WITH CHECK (true);
CREATE POLICY entitlement_svc_update ON public.tfai_entitlement FOR UPDATE TO tfai_svc USING (true) WITH CHECK (true);
GRANT INSERT, UPDATE (valid_until) ON public.tfai_entitlement TO tfai_svc;
GRANT USAGE ON SEQUENCE public.tfai_entitlement_id_seq TO tfai_svc;

-- in what capacity somebody acted: administrator, owner, CPA or client (R-010, R-200)
ALTER TABLE public.tfai_audit_event ADD COLUMN acted_as text CONSTRAINT tfai_audit_acted_as CHECK (acted_as IN ('ADMINISTRATOR', 'OWNER', 'CPA', 'CLIENT'));
ALTER TABLE public.tfai_event_log ADD COLUMN acted_as text CONSTRAINT tfai_event_log_acted_as CHECK (acted_as IN ('ADMINISTRATOR', 'OWNER', 'CPA', 'CLIENT'));
GRANT UPDATE (acted_as) ON public.tfai_event_log TO tfai_svc;

-- who may use a tool beyond the role: everybody with access; the holder of the company; the CPA, once an own company has one; the administrator
ALTER TABLE public.tfai_tool ADD COLUMN allowed_to text NOT NULL DEFAULT 'ANY' CONSTRAINT tfai_tool_allowed_to CHECK (allowed_to IN ('ANY', 'HOLDER', 'CPA_FIRST', 'ADMINISTRATOR'));
ALTER TABLE public.tfai_tool ADD COLUMN while_suspended boolean NOT NULL DEFAULT false;

ALTER TABLE public.tfai_authority DROP CONSTRAINT tfai_authority_roles_check;
UPDATE public.tfai_authority SET roles = '{OWNER,CPA}';
ALTER TABLE public.tfai_authority ADD CONSTRAINT tfai_authority_roles_check CHECK (roles = '{OWNER,CPA}'::text[]);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 2. edition, accounts, holder
CREATE FUNCTION public.tfai_edition() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce((SELECT i.edition FROM public.tfai_installation i WHERE i.id = 1), 'OWNER') $fn$;

CREATE FUNCTION public.tfai_edition_kinds(p_edition text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE p_edition WHEN 'PLATFORM' THEN '{OWN,CPA}'::text[] WHEN 'CPA' THEN '{CPA}'::text[] ELSE '{OWN}'::text[] END $fn$;

-- the role of the person who keeps a company of this kind
CREATE FUNCTION public.tfai_lead_role(p_company uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE c.kind WHEN 'CPA' THEN 'CPA' ELSE 'OWNER' END FROM public.tfai_company c WHERE c.id = p_company $fn$;

CREATE FUNCTION public.tfai_is_cpa_account(p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = p_user AND u.username LIKE 'cpa:%') $fn$;

CREATE FUNCTION public.tfai_is_administrator(p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT EXISTS (SELECT 1 FROM public.tfai_administrator a JOIN public.auth_user u ON u.id = a.user_id AND u.is_active WHERE a.user_id = p_user AND a.valid_until IS NULL) $fn$;

CREATE FUNCTION public.tfai_account_suspended(p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT EXISTS (SELECT 1 FROM public.tfai_account_suspension s WHERE s.user_id = p_user AND s.ended_at IS NULL) $fn$;

CREATE FUNCTION public.tfai_holder(p_company uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT h.user_id FROM public.tfai_company_holder h WHERE h.company_id = p_company AND h.valid_until IS NULL $fn$;

-- why this person may not reset, archive or delete the company at this moment; NULL: may
CREATE FUNCTION public.tfai_holder_refusal(p_company uuid, p_user bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_user IS NULL OR public.tfai_holder(p_company) IS DISTINCT FROM p_user::integer
      OR NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = p_company AND m.user_id = p_user AND m.status = 'ACTIVE' AND m.role = public.tfai_lead_role(p_company))
      THEN 'E-HOLDER-ONLY'
    WHEN public.tfai_account_suspended(p_user) OR NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = p_user AND u.is_active) THEN 'E-ACCOUNT-SUSPENDED' END
$fn$;

-- the kind of company this account may open: OWN or CPA; NULL: none. The right belongs to the account and counts for any number of companies.
CREATE FUNCTION public.tfai_may_open(p_user bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = p_user AND u.is_active) OR public.tfai_is_client(p_user) OR public.tfai_account_suspended(p_user) THEN NULL
    WHEN public.tfai_is_cpa_account(p_user) THEN CASE WHEN public.tfai_edition() = 'PLATFORM' AND r.given THEN 'CPA' END
    WHEN r.given OR public.tfai_is_administrator(p_user) THEN CASE WHEN public.tfai_edition() = 'CPA' THEN 'CPA' ELSE 'OWN' END
    END
    FROM (SELECT EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = p_user AND e.kind = 'COMPANY_CREATE' AND e.valid_until IS NULL) AS given) r
$fn$;

-- an own company has a CPA: from then on the CPA does the work that only a CPA can answer for, and the owner sees it
CREATE FUNCTION public.tfai_cpa_does(p_company uuid, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_company c JOIN public.tfai_membership o ON o.company_id = c.id AND o.user_id = p_user AND o.status = 'ACTIVE' AND o.role = 'OWNER'
                   JOIN public.tfai_membership m ON m.company_id = c.id AND m.status = 'ACTIVE' AND m.role = 'CPA' JOIN public.auth_user u ON u.id = m.user_id AND u.is_active
                  WHERE c.id = p_company AND c.kind = 'OWN')
$fn$;

-- beyond the role: may this person use a tool of this group in this company? NULL: yes; otherwise the reason
CREATE FUNCTION public.tfai_tool_right(p_allowed text, p_company uuid, p_user bigint) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_allowed = 'ANY' THEN RETURN NULL; END IF;
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN CASE p_allowed
    WHEN 'ADMINISTRATOR' THEN CASE WHEN NOT public.tfai_is_administrator(p_user) THEN 'E-ADMIN-ONLY' END
    WHEN 'HOLDER' THEN CASE WHEN public.tfai_holder(p_company) IS DISTINCT FROM p_user::integer THEN 'E-HOLDER-ONLY' END
    WHEN 'CPA_FIRST' THEN CASE WHEN public.tfai_cpa_does(p_company, p_user) THEN 'E-CPA-DOES' END
    ELSE 'E-AUTH-ROLE' END;
END
$fn$;

-- a person decides this in the web app; no AI does it, not even with the account of that person
CREATE FUNCTION public.tfai_web_only() RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN RAISE EXCEPTION 'E-USER-ACTION-REQUIRED' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

-- the name of a person as other people of the same company see it; a user has no name of their own in the records
CREATE FUNCTION public.tfai_person_name(p_user bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT a.name FROM public.tfai_cpa_account a WHERE a.user_id = u.id), nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''),
                  CASE WHEN u.username NOT LIKE 'client:%' THEN u.username END)
    FROM public.auth_user u WHERE u.id = p_user
$fn$;

-- the present holder of this company, or a refusal; for the functions behind the tools of the holder
CREATE FUNCTION public.tfai_holder_only(p_company uuid, p_user bigint) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_code text := public.tfai_holder_refusal(p_company, p_user);
BEGIN
  IF v_code IS NOT NULL THEN RAISE EXCEPTION '%', v_code USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

CREATE FUNCTION public.tfai_administrator_only(p_user bigint, p_platform boolean) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_is_administrator(p_user) THEN RAISE EXCEPTION 'E-ADMIN-ONLY' USING ERRCODE = 'TFA01'; END IF;
  IF p_platform AND public.tfai_edition() <> 'PLATFORM' THEN PERFORM public.tfai_refuse('E-EDITION', '{"rule": "PLATFORM"}'); END IF;
END
$fn$;

-- ---------------------------------------------------------------------------- 3. the administrator reads a company of a CPA with an open authorization
-- Only a page of the web app, only reading, and only this call: the entry of the call says so, not a setting a session could make itself.
CREATE FUNCTION public.tfai_platform_open(p_company uuid, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_edition() = 'PLATFORM' AND public.tfai_is_administrator(p_user) AND NOT public.tfai_account_suspended(p_user)
     AND EXISTS (SELECT 1 FROM public.tfai_platform_access a JOIN public.tfai_company c ON c.id = a.company_id AND c.kind = 'CPA' AND c.workspace_state = 'ACTIVE'
                  WHERE a.company_id = p_company AND a.ended_at IS NULL AND a.ends_at > public.tfai_clock())
     AND NOT EXISTS (SELECT 1 FROM public.tfai_reset_request r WHERE r.subject_company = p_company AND r.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED'))
$fn$;

CREATE FUNCTION public.tfai_platform_reads(p_company uuid, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_call_verified v JOIN public.tfai_tool t ON t.name = v.tool AND t.read_only AND t.needs_company
                  WHERE v.txid = txid_current() AND v.started_at = transaction_timestamp() AND v.user_id = p_user AND v.kind = 'APP')
     AND public.tfai_platform_open(p_company, p_user)
$fn$;

-- a page of the administrator for a company the administrator has no part in: READ, noted for the CPA; WRITE, which is refused; NULL without an open authorization, and for an AI program
CREATE FUNCTION public.tfai_platform_seen(p_named text, p_user bigint, p_tool text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_company uuid := public.tfai_uuid(p_named);
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  IF v_company IS NULL OR public.tfai_call_kind() IS DISTINCT FROM 'APP' OR public.tfai_platform_open(v_company, p_user) IS DISTINCT FROM true THEN RETURN NULL; END IF;
  IF public.tfai_platform_reads(v_company, p_user) IS DISTINCT FROM true THEN RETURN 'WRITE'; END IF;
  INSERT INTO public.tfai_platform_view AS w (company_id, access_id, call_no, user_id, seen_at, tools)
  SELECT a.company_id, a.id, txid_current(), p_user, public.tfai_clock(), ARRAY[p_tool] FROM public.tfai_platform_access a
   WHERE a.company_id = v_company AND a.ended_at IS NULL AND a.ends_at > public.tfai_clock() ORDER BY a.ends_at DESC, a.id LIMIT 1
  ON CONFLICT (company_id, access_id, call_no) DO UPDATE SET tools = w.tools || excluded.tools WHERE NOT excluded.tools <@ w.tools AND cardinality(w.tools) < 60;
  RETURN 'READ';
END
$fn$;

-- in what capacity a person acts in this call
CREATE FUNCTION public.tfai_acted_as(p_company uuid, p_user bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN public.tfai_is_client(p_user) THEN 'CLIENT'
    WHEN EXISTS (SELECT 1 FROM public.tfai_call_verified v JOIN public.tfai_tool t ON t.name = v.tool AND t.allowed_to = 'ADMINISTRATOR'
                  WHERE v.txid = txid_current() AND v.started_at = transaction_timestamp() AND v.user_id = p_user) THEN 'ADMINISTRATOR'
    ELSE coalesce((SELECT m.role::text FROM public.tfai_membership m WHERE m.company_id = p_company AND m.user_id = p_user ORDER BY m.status = 'ACTIVE' DESC, m.id DESC LIMIT 1),
                  CASE WHEN public.tfai_is_administrator(p_user) THEN 'ADMINISTRATOR' WHEN public.tfai_is_cpa_account(p_user) THEN 'CPA' ELSE 'OWNER' END) END
$fn$;

-- a standing instruction for all companies counts in the companies of the person who gave it, and nowhere else
CREATE FUNCTION public.tfai_requirement_applies(r public.tfai_requirement, p_company uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(CASE WHEN r.company_id IS NOT NULL THEN r.company_id = p_company
    ELSE (SELECT o.recorded_by_id FROM public.tfai_requirement o WHERE o.requirement_no = r.requirement_no ORDER BY o.revision LIMIT 1)
         = CASE WHEN p_company IS NULL THEN public.tfai_ctx_user_id() ELSE public.tfai_holder(p_company) END END, false)
$fn$;

-- a line of the log that belongs to no company: what a person wrote for all companies is read by this person in the companies they hold, the rest by the
-- administrator; a line about one company stands with this company only
CREATE FUNCTION public.tfai_log_shared(e public.tfai_event_log, p_company uuid, p_user bigint, p_admin boolean, p_holds boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(CASE WHEN e.recorded_by_id IS NULL THEN p_admin ELSE e.recorded_by_id = p_user AND p_holds END
                  AND (coalesce(e.source_ref, '') !~ '^company:' OR e.source_ref = 'company:' || p_company), false)
$fn$;

-- what the Apps Script writes into the Drive of this installation: on the platform nothing about the companies of the CPAs
CREATE FUNCTION public.tfai_desk_covers(p_company uuid, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN public.tfai_edition() = 'CPA' THEN true WHEN p_company IS NULL THEN NOT public.tfai_is_cpa_account(p_user)
              ELSE NOT EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = p_company AND c.kind = 'CPA') END
$fn$;

-- ---------------------------------------------------------------------------- 4. what the tables refuse, whoever writes
CREATE FUNCTION public.tfai_edition_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_new text := CASE WHEN TG_OP = 'DELETE' THEN 'OWNER' ELSE NEW.edition END;
  v_ids jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(c.id ORDER BY c.id), '[]'::jsonb) INTO v_ids FROM public.tfai_company c
   WHERE c.workspace_state <> 'DELETED' AND c.purpose IS DISTINCT FROM 'RECOVERY_DRILL' AND (NOT c.kind = ANY (public.tfai_edition_kinds(v_new)) OR (c.test_mark AND v_new <> 'PLATFORM'));
  IF jsonb_array_length(v_ids) > 0 THEN PERFORM public.tfai_refuse('E-EDITION-COMPANIES', jsonb_build_object('items', v_ids)); END IF;
  IF v_new = 'CPA' AND EXISTS (SELECT 1 FROM public.tfai_cpa_account) THEN PERFORM public.tfai_refuse('E-EDITION-PEOPLE', '{"rule": "ONE_CPA"}'); END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END
$fn$;

CREATE FUNCTION public.tfai_company_kind_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_edition text := public.tfai_edition();
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.kind IS DISTINCT FROM OLD.kind THEN PERFORM public.tfai_refuse('E-COMPANY-KIND', '{"rule": "FIXED"}'); END IF;
  ELSIF NOT NEW.kind = ANY (public.tfai_edition_kinds(v_edition)) THEN
    PERFORM public.tfai_refuse('E-COMPANY-KIND', jsonb_build_object('allowed', to_jsonb(public.tfai_edition_kinds(v_edition))));
  END IF;
  IF NEW.test_mark AND v_edition <> 'PLATFORM' THEN PERFORM public.tfai_refuse('E-TEST-MARK', '{"rule": "PLATFORM"}'); END IF;
  RETURN NEW;
END
$fn$;

-- whoever opens a company holds it first
CREATE FUNCTION public.tfai_company_first_holder() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  INSERT INTO public.tfai_company_holder (company_id, user_id, valid_from, named_by_id, accepted_by_id) VALUES (NEW.id, NEW.created_by_id, public.tfai_clock(), NEW.created_by_id, NEW.created_by_id);
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_holder_keep() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF OLD.valid_until IS NOT NULL OR NEW.valid_until IS NULL OR to_jsonb(NEW) - 'valid_until' <> to_jsonb(OLD) - 'valid_until' THEN RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01'; END IF;
  RETURN NEW;
END
$fn$;

-- at the end of every transaction a company that exists has exactly one holder
CREATE FUNCTION public.tfai_holder_present() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = OLD.company_id AND c.workspace_state <> 'DELETED') AND public.tfai_holder(OLD.company_id) IS NULL THEN
    RAISE EXCEPTION 'E-HOLDER-MISSING' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

-- a company of a CPA has exactly one CPA and no owner; a CPA edition has no second CPA
CREATE FUNCTION public.tfai_membership_kind_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_kind text;
BEGIN
  IF NEW.status <> 'ACTIVE' OR NEW.role = 'CLIENT' THEN RETURN NEW; END IF;
  SELECT c.kind INTO v_kind FROM public.tfai_company c WHERE c.id = NEW.company_id;
  IF v_kind = 'CPA' THEN
    IF NEW.role <> 'CPA' THEN PERFORM public.tfai_refuse('E-PERSON-ROLE', '{"rule": "COMPANY_OF_A_CPA"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = NEW.company_id AND m.role = 'CPA' AND m.status = 'ACTIVE' AND m.id IS DISTINCT FROM NEW.id) THEN
      PERFORM public.tfai_refuse('E-PERSON-ROLE', '{"rule": "ONE_CPA"}');
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_cpa_account_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF public.tfai_edition() = 'CPA' THEN PERFORM public.tfai_refuse('E-EDITION-PEOPLE', '{"rule": "ONE_CPA"}'); END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_audit_acted_as() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  NEW.acted_as := CASE WHEN NEW.actor_kind = 'USER' AND NEW.actor_user_id IS NOT NULL THEN public.tfai_acted_as(NEW.company_id, NEW.actor_user_id) END;
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------------------- 5. the command line of the operator
CREATE FUNCTION public.tfai_op_installation_json() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('edition', public.tfai_edition(), 'edition_set', EXISTS (SELECT 1 FROM public.tfai_installation),
    'set_by', (SELECT i.set_by FROM public.tfai_installation i), 'set_at', (SELECT i.set_at FROM public.tfai_installation i),
    'administrator', (SELECT u.username FROM public.tfai_administrator a JOIN public.auth_user u ON u.id = a.user_id WHERE a.valid_until IS NULL),
    'companies', (SELECT jsonb_build_object('own', count(*) FILTER (WHERE c.kind = 'OWN'), 'of_cpas', count(*) FILTER (WHERE c.kind = 'CPA'), 'marked', count(*) FILTER (WHERE c.test_mark))
                    FROM public.tfai_company c WHERE c.workspace_state <> 'DELETED' AND c.purpose IS DISTINCT FROM 'RECOVERY_DRILL'))
$fn$;

CREATE FUNCTION public.tfai_op_edition_set(p_edition text, p_by text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_by text := btrim(coalesce(p_by, ''));
  v_old text;
BEGIN
  IF p_edition IS NULL OR p_edition NOT IN ('PLATFORM', 'OWNER', 'CPA') THEN PERFORM public.tfai_refuse('E-EDITION-VALUE', '{"allowed": ["PLATFORM", "OWNER", "CPA"]}'); END IF;
  IF length(v_by) NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT-NAME', '{"field": "by"}'); END IF;
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());  -- no company is opened while the edition changes
  IF (SELECT i.mode FROM public.tfai_instance i WHERE i.id = 1) = 'MAINTENANCE' THEN RAISE EXCEPTION 'E-MAINTENANCE' USING ERRCODE = 'TFA01'; END IF;
  SELECT i.edition INTO v_old FROM public.tfai_installation i;
  IF v_old IS DISTINCT FROM p_edition THEN
    IF v_old IS NULL THEN INSERT INTO public.tfai_installation (edition, set_by, set_at) VALUES (p_edition, v_by, public.tfai_clock());
    ELSE UPDATE public.tfai_installation SET edition = p_edition, set_by = v_by, set_at = public.tfai_clock(); END IF;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (NULL, NULL, 'OPERATOR', 'EDITION_SET', 'installation:1', jsonb_strip_nulls(jsonb_build_object('from', v_old, 'to', p_edition)));
  END IF;
  RETURN public.tfai_op_installation_json();
END
$fn$;

CREATE FUNCTION public.tfai_op_administrator_set(p_email text, p_by text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_by text := btrim(coalesce(p_by, ''));
  v_uid integer;
  v_now timestamptz := public.tfai_clock();
BEGIN
  IF length(v_by) NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT-NAME', '{"field": "by"}'); END IF;
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF (SELECT i.mode FROM public.tfai_instance i WHERE i.id = 1) = 'MAINTENANCE' THEN RAISE EXCEPTION 'E-MAINTENANCE' USING ERRCODE = 'TFA01'; END IF;
  SELECT u.id INTO v_uid FROM public.auth_user u WHERE u.username = lower(btrim(coalesce(p_email, ''))) AND u.is_active AND u.username NOT LIKE 'client:%' AND u.username NOT LIKE 'cpa:%';
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-USER-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT public.tfai_is_administrator(v_uid) THEN
    UPDATE public.tfai_administrator SET valid_until = greatest(v_now, valid_from) WHERE valid_until IS NULL;
    INSERT INTO public.tfai_administrator (user_id, valid_from, given_by) VALUES (v_uid, v_now, v_by);
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) VALUES (NULL, NULL, 'OPERATOR', 'ADMINISTRATOR_SET', 'user:' || v_uid, '{}'::jsonb);
  END IF;
  RETURN public.tfai_op_installation_json();
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
