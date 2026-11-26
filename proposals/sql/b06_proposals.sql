-- B-06 companyconf core and proposals (FSD 0.3 §3.2, §4.6, I-04…I-06, I-13, FC-01.10, FC-05.01–05.10)
-- as Architecture H-1 tables and tool functions. Financially critical: full defence in depth.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

INSERT INTO public.tfai_exception_subject VALUES ('PROPOSAL') ON CONFLICT DO NOTHING;

CREATE TABLE public.tfai_profile_version (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no > 0),
  fields jsonb NOT NULL,
  material_hash text NOT NULL CHECK (material_hash ~ '^[0-9a-f]{64}$'),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, version_no)
);
CREATE TABLE public.tfai_ledger_designation (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  system_name text NOT NULL CHECK (length(system_name) BETWEEN 1 AND 80),
  ledger_identity text NOT NULL CHECK (ledger_identity ~ '^[a-z0-9][a-z0-9._:-]{0,119}$'),
  readback_key text NOT NULL CHECK (readback_key IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')),
  designated_by bigint NOT NULL REFERENCES public.auth_user (id),
  designated_at timestamptz NOT NULL DEFAULT now(),
  superseded_at timestamptz,
  PRIMARY KEY (company_id, id), UNIQUE (id)
);
CREATE UNIQUE INDEX tfai_ledger_designation_current ON public.tfai_ledger_designation (company_id) WHERE superseded_at IS NULL;

CREATE TABLE public.tfai_proposal (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('EXPENSE', 'BILL', 'INVOICE', 'REIMBURSEMENT', 'TRANSFER', 'ASSET', 'ADJUSTMENT', 'NO_POSTING')),
  economic_event_id uuid,
  adjusts_proposal_id uuid,
  status text NOT NULL CHECK (status IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL', 'APPROVED_PENDING_POSTING',
         'POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED', 'REJECTED', 'WITHDRAWN')),
  current_version_no integer NOT NULL CHECK (current_version_no > 0),
  lock_version integer NOT NULL DEFAULT 0 CHECK (lock_version >= 0),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  origin text NOT NULL DEFAULT 'MANUAL' CHECK (origin IN ('MANUAL', 'SKILL')),
  origin_run_id uuid,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, economic_event_id) REFERENCES public.tfai_economic_event (company_id, id),
  FOREIGN KEY (company_id, adjusts_proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  CHECK ((kind = 'ADJUSTMENT') = (adjusts_proposal_id IS NOT NULL)),
  CHECK (kind <> 'ADJUSTMENT' OR economic_event_id IS NULL)
);
CREATE UNIQUE INDEX tfai_proposal_one_per_event ON public.tfai_proposal (company_id, economic_event_id)
  WHERE kind <> 'ADJUSTMENT' AND economic_event_id IS NOT NULL AND status NOT IN ('REJECTED', 'WITHDRAWN');
CREATE UNIQUE INDEX tfai_proposal_one_open_adjustment ON public.tfai_proposal (company_id, adjusts_proposal_id)
  WHERE status NOT IN ('REJECTED', 'WITHDRAWN', 'VERIFIED_POSTED', 'RECONCILED');

CREATE TABLE public.tfai_proposal_version (
  company_id uuid NOT NULL,
  proposal_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  content jsonb NOT NULL,
  content_sha256 text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
  profile_version_no integer NOT NULL,
  profile_material_hash text NOT NULL,
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, proposal_id, version_no),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, profile_version_no) REFERENCES public.tfai_profile_version (company_id, version_no),
  CHECK (content_sha256 = encode(sha256(convert_to(content::text, 'UTF8')), 'hex'))
);
CREATE TABLE public.tfai_validity_event (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  proposal_id uuid NOT NULL,
  reason text NOT NULL CHECK (reason IN ('VERSION_CHANGED', 'CONFIRMER_REVOKED', 'CONFIRMER_ROLE_CHANGED',
         'CONFIRMER_DEACTIVATED', 'PROFILE_CHANGED', 'EXCEPTION_RAISED', 'RESTORE_RELEASE', 'WITHDRAWN')),
  trigger_ref text NOT NULL,
  actor_kind text NOT NULL CHECK (actor_kind IN ('USER', 'SYSTEM', 'OPERATOR')),
  actor_id bigint,
  from_status text NOT NULL CHECK (from_status = 'APPROVED_PENDING_POSTING'),
  to_status text NOT NULL CHECK (to_status IN ('PENDING_APPROVAL', 'PROPOSED')),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id)
);
CREATE TABLE public.tfai_confirmation (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  proposal_id uuid NOT NULL,
  version_no integer NOT NULL,
  content_sha256 text NOT NULL,
  profile_material_hash text NOT NULL,
  decision text NOT NULL CHECK (decision IN ('APPROVE', 'REJECT')),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  superseded_at timestamptz,
  superseded_reason text,
  superseded_by_event_id uuid,
  consumed_at timestamptz,
  consumed_by_attestation_id uuid,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, proposal_id, version_no) REFERENCES public.tfai_proposal_version (company_id, proposal_id, version_no),
  FOREIGN KEY (company_id, superseded_by_event_id) REFERENCES public.tfai_validity_event (company_id, id),
  CHECK (superseded_at IS NULL OR consumed_at IS NULL),
  CHECK ((superseded_at IS NULL) = (superseded_by_event_id IS NULL) AND (superseded_at IS NULL) = (superseded_reason IS NULL)),
  CHECK ((consumed_at IS NULL) = (consumed_by_attestation_id IS NULL)),
  CHECK (decision = 'APPROVE' OR (superseded_at IS NULL AND consumed_at IS NULL))
);
CREATE UNIQUE INDEX tfai_confirmation_one_actionable ON public.tfai_confirmation (company_id, proposal_id)
  WHERE decision = 'APPROVE' AND superseded_at IS NULL AND consumed_at IS NULL;
CREATE TABLE public.tfai_posting_attestation (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  proposal_id uuid NOT NULL,
  version_no integer NOT NULL,
  confirmation_id uuid NOT NULL,
  designation_id uuid NOT NULL,
  ledger_identity text NOT NULL,
  external_key text NOT NULL CHECK (length(external_key) BETWEEN 1 AND 120),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  attested_at timestamptz NOT NULL DEFAULT now(),
  note text NOT NULL DEFAULT '',
  PRIMARY KEY (company_id, id), UNIQUE (id),
  UNIQUE (company_id, ledger_identity, external_key),
  UNIQUE (company_id, confirmation_id),
  FOREIGN KEY (company_id, proposal_id, version_no) REFERENCES public.tfai_proposal_version (company_id, proposal_id, version_no),
  FOREIGN KEY (company_id, confirmation_id) REFERENCES public.tfai_confirmation (company_id, id),
  FOREIGN KEY (company_id, designation_id) REFERENCES public.tfai_ledger_designation (company_id, id)
);
ALTER TABLE public.tfai_confirmation ADD FOREIGN KEY (company_id, consumed_by_attestation_id)
  REFERENCES public.tfai_posting_attestation (company_id, id) DEFERRABLE INITIALLY DEFERRED;

-- ---------------------------------------------------------------- RLS and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_profile_version', 'tfai_ledger_designation', 'tfai_proposal', 'tfai_proposal_version',
                           'tfai_validity_event', 'tfai_confirmation', 'tfai_posting_attestation'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_proposal', 'tfai_proposal_version', 'tfai_validity_event', 'tfai_posting_attestation'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
  END LOOP;
  -- R-T-OWNER inserts (profile, designation, confirmation)
  FOREACH t IN ARRAY ARRAY['tfai_profile_version', 'tfai_ledger_designation', 'tfai_confirmation'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) '
                   'AND (SELECT public.tfai_ctx_role()) = ''OWNER'')', t || '_app_insert', t);
  END LOOP;
END
$do$;
CREATE POLICY tfai_proposal_app_update ON public.tfai_proposal FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
GRANT UPDATE (status, current_version_no, lock_version) ON public.tfai_proposal TO tfai_app;
CREATE POLICY tfai_confirmation_app_update ON public.tfai_confirmation FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
GRANT UPDATE (superseded_at, superseded_reason, superseded_by_event_id, consumed_at, consumed_by_attestation_id)
  ON public.tfai_confirmation TO tfai_app;
CREATE POLICY tfai_ledger_designation_app_update ON public.tfai_ledger_designation FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()))
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
GRANT UPDATE (superseded_at) ON public.tfai_ledger_designation TO tfai_app;
-- validity cascades run from other tables' changes (membership, account, exception); tfai_svc
-- reads and writes these rows through SECURITY DEFINER functions only
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_proposal', 'tfai_confirmation', 'tfai_validity_event', 'tfai_proposal_version',
                           'tfai_profile_version', 'tfai_ledger_designation', 'tfai_posting_attestation',
                           'tfai_economic_event', 'tfai_event_member', 'tfai_txn_line'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
  END LOOP;
END
$do$;
GRANT SELECT ON public.tfai_proposal_version, public.tfai_profile_version, public.tfai_ledger_designation,
  public.tfai_posting_attestation, public.tfai_economic_event, public.tfai_event_member, public.tfai_txn_line TO tfai_svc;
GRANT SELECT, INSERT, UPDATE ON public.tfai_proposal, public.tfai_confirmation, public.tfai_validity_event TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- helpers
CREATE FUNCTION public.tfai_profile_current(p_company uuid) RETURNS public.tfai_profile_version
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_profile_version WHERE company_id = p_company ORDER BY version_no DESC LIMIT 1
$fn$;

-- subjects whose open HIGH/CRITICAL exception blocks a proposal: itself, its event and members,
-- the statements of its lines, and sources named in its content
CREATE FUNCTION public.tfai_proposal_subjects(p_proposal uuid) RETURNS uuid[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT array_agg(DISTINCT x) FROM (
    SELECT p.id x FROM public.tfai_proposal p WHERE p.id = p_proposal
    UNION ALL SELECT p.economic_event_id FROM public.tfai_proposal p WHERE p.id = p_proposal AND p.economic_event_id IS NOT NULL
    UNION ALL SELECT m.member_id FROM public.tfai_proposal p JOIN public.tfai_event_member m
                ON m.company_id = p.company_id AND m.event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT l.statement_id FROM public.tfai_proposal p JOIN public.tfai_txn_line l
                ON l.company_id = p.company_id AND l.economic_event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT l.source_id FROM public.tfai_proposal p JOIN public.tfai_txn_line l
                ON l.company_id = p.company_id AND l.economic_event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT (jsonb_array_elements_text(v.content->'source_ids'))::uuid FROM public.tfai_proposal p
                JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                 AND v.version_no = p.current_version_no WHERE p.id = p_proposal) s
$fn$;

-- FC-05.06: the only path by which a confirmation loses effect (SECURITY DEFINER: also runs from
-- membership, account and exception changes outside a company context). Atomic with its caller.
CREATE FUNCTION public.tfai_validity_invalidate(p_proposal uuid, p_reason text, p_trigger_ref text, p_actor_kind text,
                                                p_actor bigint, p_to text DEFAULT 'PENDING_APPROVAL') RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  v_event uuid;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = p_proposal FOR UPDATE;
  IF NOT FOUND OR pr.status <> 'APPROVED_PENDING_POSTING' THEN
    RETURN false;  -- earlier states have no actionable confirmation; posted ones are never reverted
  END IF;
  INSERT INTO public.tfai_validity_event (company_id, proposal_id, reason, trigger_ref, actor_kind, actor_id,
                                          from_status, to_status)
  VALUES (pr.company_id, pr.id, p_reason, left(p_trigger_ref, 200), p_actor_kind, p_actor, pr.status, p_to)
  RETURNING id INTO v_event;
  UPDATE public.tfai_confirmation SET superseded_at = now(), superseded_reason = p_reason, superseded_by_event_id = v_event
   WHERE company_id = pr.company_id AND proposal_id = pr.id AND decision = 'APPROVE'
     AND superseded_at IS NULL AND consumed_at IS NULL;
  UPDATE public.tfai_proposal SET status = p_to, lock_version = lock_version + 1,
         current_version_no = current_version_no + CASE WHEN p_to = 'PROPOSED' THEN 1 ELSE 0 END  -- VERSION_CHANGED
   WHERE id = pr.id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (pr.company_id, p_actor, CASE WHEN p_actor_kind = 'USER' THEN 'USER' ELSE 'SYSTEM' END,
          'RECONFIRMATION_REQUIRED', 'proposal:' || pr.id,
          jsonb_build_object('reason', p_reason, 'trigger', left(p_trigger_ref, 200), 'to', p_to));
  RETURN true;
END
$fn$;

CREATE FUNCTION public.tfai_content_from_input(p jsonb, p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  out_lines jsonb := '[]'::jsonb;
  v_date date;
BEGIN
  IF jsonb_typeof(p) <> 'object' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  BEGIN
    v_date := (p->>'entry_date')::date;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END;
  IF v_date IS NULL THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'lines' AND jsonb_typeof(p->'lines') <> 'array' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) LOOP
    IF coalesce(x->>'side', '') NOT IN ('DEBIT', 'CREDIT') THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
    out_lines := out_lines || jsonb_build_object(
      'account', left(btrim(coalesce(x->>'account', '')), 60), 'side', x->>'side',
      'amount_minor', abs(public.tfai_parse_minor(x->>'amount', coalesce(x->>'currency', ''))),
      'currency', x->>'currency', 'tax_code', left(coalesce(x->>'tax_code', ''), 30));
  END LOOP;
  IF p ? 'source_ids' AND jsonb_typeof(p->'source_ids') <> 'array' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'source_ids', '[]'::jsonb)) LOOP
    PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(x #>> '{}');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  END LOOP;
  RETURN jsonb_build_object('entry_date', v_date, 'memo', left(public.tfai_mask_digits(coalesce(p->>'memo', '')), 500),
                            'lines', out_lines, 'source_ids', coalesce(p->'source_ids', '[]'::jsonb),
                            'unpaid_evidence_source_id', p->'unpaid_evidence_source_id');
END
$fn$;

-- FC-05.03 deterministic checks; returns the list of problems (empty = valid)
CREATE FUNCTION public.tfai_proposal_problems(p_proposal uuid) RETURNS text[]
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr record;
  v record;
  prof public.tfai_profile_version;
  out text[] := '{}';
  r record;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = p_proposal;
  SELECT * INTO v FROM public.tfai_proposal_version WHERE company_id = pr.company_id AND proposal_id = pr.id
     AND version_no = pr.current_version_no;
  prof := public.tfai_profile_current(pr.company_id);
  IF prof.version_no IS NULL THEN RETURN ARRAY['PROFILE_MISSING']; END IF;
  IF v.profile_material_hash <> prof.material_hash THEN out := out || 'PROFILE_CHANGED'::text; END IF;
  IF pr.kind <> 'NO_POSTING' THEN
    IF jsonb_array_length(v.content->'lines') < 2 THEN out := out || 'LINES_MISSING'::text; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v.content->'lines') l WHERE l->>'account' = '') THEN
      out := out || 'ACCOUNT_MISSING'::text;
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v.content->'lines') l WHERE (l->>'amount_minor')::bigint <= 0) THEN
      out := out || 'AMOUNT_ZERO'::text;
    END IF;
    FOR r IN SELECT l->>'currency' cur,
                    sum(CASE l->>'side' WHEN 'DEBIT' THEN (l->>'amount_minor')::bigint ELSE -(l->>'amount_minor')::bigint END) bal
               FROM jsonb_array_elements(v.content->'lines') l GROUP BY 1 LOOP
      IF r.bal <> 0 THEN out := out || ('UNBALANCED_' || r.cur); END IF;
    END LOOP;
  END IF;
  IF pr.economic_event_id IS NULL AND pr.adjusts_proposal_id IS NULL AND jsonb_array_length(v.content->'source_ids') = 0 THEN
    out := out || 'LINK_MISSING'::text;
  END IF;
  IF (v.content->>'entry_date')::date < (prof.fields->>'fiscal_period_start')::date THEN
    out := out || 'DATE_OUTSIDE_FISCAL_PERIOD'::text;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.company_id = pr.company_id AND e.status = 'OPEN'
               AND e.risk IN ('HIGH', 'CRITICAL') AND e.subject_id = ANY (public.tfai_proposal_subjects(pr.id))) THEN
    out := out || 'OPEN_HIGH_EXCEPTION'::text;
  END IF;
  RETURN out;
END
$fn$;

CREATE FUNCTION public.tfai_lock_proposal(p jsonb) RETURNS public.tfai_proposal
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = public.tfai_uuid(p->>'proposal_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'lock_version', '') !~ '^[0-9]{1,9}$' OR (p->>'lock_version')::int <> pr.lock_version THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN pr;
END
$fn$;

CREATE FUNCTION public.tfai_proposal_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('proposal_id', p.id, 'kind', p.kind, 'status', p.status, 'economic_event_id', p.economic_event_id,
           'adjusts_proposal_id', p.adjusts_proposal_id, 'version_no', p.current_version_no, 'lock_version', p.lock_version,
           'content', v.content, 'content_sha256', v.content_sha256, 'profile_material_hash', v.profile_material_hash,
           'origin', p.origin, 'created_by', p.created_by,
           'actionable_confirmation', EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = p.id
              AND c.decision = 'APPROVE' AND c.superseded_at IS NULL AND c.consumed_at IS NULL))
    FROM public.tfai_proposal p JOIN public.tfai_proposal_version v
      ON v.company_id = p.company_id AND v.proposal_id = p.id AND v.version_no = p.current_version_no
   WHERE p.id = p_id
$fn$;

CREATE FUNCTION public.tfai_set_status(p_id uuid, p_to text, p_bump_version boolean DEFAULT false) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  UPDATE public.tfai_proposal SET status = p_to, lock_version = lock_version + 1,
         current_version_no = current_version_no + CASE WHEN p_bump_version THEN 1 ELSE 0 END WHERE id = p_id
$fn$;

-- ---------------------------------------------------------------- companyconf tools
CREATE FUNCTION public.tfai_material_hash(p_fields jsonb, p_designation uuid) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(jsonb_build_object('fiscal_year_end', p_fields->'fiscal_year_end',
           'fiscal_period_start', p_fields->'fiscal_period_start', 'tax_registrations', p_fields->'tax_registrations',
           'ledger_designation_id', p_designation, 'functional_currency', p_fields->'functional_currency')::text, 'UTF8')), 'hex')
$fn$;

CREATE FUNCTION public.tfai_profile_write(p_fields jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  prev public.tfai_profile_version := public.tfai_profile_current(v_cid);
  v_desig uuid := (SELECT id FROM public.tfai_ledger_designation WHERE company_id = v_cid AND superseded_at IS NULL);
  v_hash text := public.tfai_material_hash(p_fields, v_desig);
  v_no integer := coalesce(prev.version_no, 0) + 1;
  r record;
BEGIN
  INSERT INTO public.tfai_profile_version (company_id, version_no, fields, material_hash, created_by)
  VALUES (v_cid, v_no, p_fields, v_hash, public.tfai_ctx_user_id());
  IF prev.version_no IS NOT NULL AND prev.material_hash <> v_hash THEN  -- FC-01.10 → FC-05.06
    FOR r IN SELECT id FROM public.tfai_proposal WHERE status = 'APPROVED_PENDING_POSTING' ORDER BY id LOOP
      PERFORM public.tfai_validity_invalidate(r.id, 'PROFILE_CHANGED', 'profile:' || v_no, 'USER', public.tfai_ctx_user_id());
    END LOOP;
  END IF;
  PERFORM public.tfai_audit('PROFILE_VERSION_CREATED', 'company:' || v_cid,
                            jsonb_build_object('version_no', v_no, 'material_changed', prev.material_hash IS DISTINCT FROM v_hash));
  RETURN v_no;
END
$fn$;

CREATE FUNCTION public.tfai_tool_profile_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb;
  v_start date;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  BEGIN
    v_start := (p->>'fiscal_period_start')::date;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END;
  PERFORM 1 FROM public.tfai_currency WHERE code = coalesce(p->>'functional_currency', '');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01'; END IF;
  IF v_start IS NULL OR coalesce(p->>'fiscal_year_end', '') !~ '^(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' THEN
    RAISE EXCEPTION 'E-INPUT-PROFILE' USING ERRCODE = 'TFA01';
  END IF;
  f := jsonb_build_object('fiscal_year_end', p->>'fiscal_year_end', 'fiscal_period_start', v_start,
                          'functional_currency', p->>'functional_currency',
                          'tax_registrations', coalesce(p->'tax_registrations', '[]'::jsonb),
                          'legal_name', left(coalesce(p->>'legal_name', ''), 200));
  RETURN jsonb_build_object('version_no', public.tfai_profile_write(f));
END
$fn$;

CREATE FUNCTION public.tfai_tool_profile_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
BEGIN
  RETURN jsonb_build_object('version_no', prof.version_no, 'fields', prof.fields, 'material_hash', prof.material_hash,
    'designation', (SELECT jsonb_build_object('designation_id', id, 'system_name', system_name, 'ledger_identity', ledger_identity,
                      'readback_key', readback_key) FROM public.tfai_ledger_designation WHERE superseded_at IS NULL));
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_designate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')) THEN
    RAISE EXCEPTION 'E-LEDGER-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'readback_key', '') NOT IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')
     OR lower(btrim(coalesce(p->>'ledger_identity', ''))) !~ '^[a-z0-9][a-z0-9._:-]{0,119}$'
     OR btrim(coalesce(p->>'system_name', '')) = '' THEN
    RAISE EXCEPTION 'E-INPUT-DESIGNATION' USING ERRCODE = 'TFA01';
  END IF;
  UPDATE public.tfai_ledger_designation SET superseded_at = now() WHERE superseded_at IS NULL;
  INSERT INTO public.tfai_ledger_designation (company_id, system_name, ledger_identity, readback_key, designated_by)
  VALUES (public.tfai_ctx_company_id(), left(btrim(p->>'system_name'), 80), lower(btrim(p->>'ledger_identity')),
          p->>'readback_key', public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_profile_write(prof.fields);  -- the designation is part of the material hash
  PERFORM public.tfai_audit('LEDGER_DESIGNATED', 'designation:' || v_id, jsonb_build_object('ledger_identity', lower(btrim(p->>'ledger_identity'))));
  RETURN jsonb_build_object('designation_id', v_id);
END
$fn$;

-- ---------------------------------------------------------------- proposal tools
CREATE FUNCTION public.tfai_tool_proposal_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_kind text := coalesce(p->>'kind', '');
  v_event uuid := public.tfai_uuid(p->>'economic_event_id');
  v_adj uuid := public.tfai_uuid(p->>'adjusts_proposal_id');
  ev record;
  prof public.tfai_profile_version := public.tfai_profile_current(v_cid);
  v_content jsonb;
  v_id uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF v_kind NOT IN ('EXPENSE', 'BILL', 'INVOICE', 'REIMBURSEMENT', 'TRANSFER', 'ASSET', 'ADJUSTMENT', 'NO_POSTING') THEN
    RAISE EXCEPTION 'E-KIND-UNSUPPORTED' USING ERRCODE = 'TFA01';
  END IF;
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  v_content := public.tfai_content_from_input(p->'content', v_kind);
  IF v_kind = 'ADJUSTMENT' THEN
    IF p->>'economic_event_id' IS NOT NULL THEN RAISE EXCEPTION 'E-INPUT-LINK' USING ERRCODE = 'TFA01'; END IF;
    PERFORM 1 FROM public.tfai_proposal WHERE id = v_adj
       AND status IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-ADJ-TARGET' USING ERRCODE = 'TFA01'; END IF;
  ELSIF p->>'adjusts_proposal_id' IS NOT NULL THEN
    RAISE EXCEPTION 'E-INPUT-LINK' USING ERRCODE = 'TFA01';
  END IF;
  IF p->>'economic_event_id' IS NOT NULL THEN
    SELECT * INTO ev FROM public.tfai_economic_event WHERE id = v_event;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    -- transfers and card settlements are never expenses (FC-03.06)
    IF (ev.kind IN ('TRANSFER', 'CARD_SETTLEMENT')) <> (v_kind IN ('TRANSFER', 'NO_POSTING')) AND v_kind <> 'NO_POSTING' THEN
      RAISE EXCEPTION 'E-KIND-UNSUPPORTED' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF v_kind = 'BILL' THEN  -- AP-004: a bill only with evidence that it is unpaid
    PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(v_content->>'unpaid_evidence_source_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-UNPAID-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  BEGIN
    INSERT INTO public.tfai_proposal (company_id, id, kind, economic_event_id, adjusts_proposal_id, status, current_version_no,
                                      created_by, origin)
    VALUES (v_cid, v_id, v_kind, CASE WHEN v_kind <> 'ADJUSTMENT' THEN v_event END, v_adj, 'PROPOSED', 1,
            public.tfai_ctx_user_id(), 'MANUAL');
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION '%', CASE WHEN v_kind = 'ADJUSTMENT' THEN 'E-ADJ-OPEN' ELSE 'E-CONFLICT' END USING ERRCODE = 'TFA01';
  END;
  INSERT INTO public.tfai_proposal_version (company_id, proposal_id, version_no, content, content_sha256, profile_version_no,
                                            profile_material_hash, created_by)
  VALUES (v_cid, v_id, 1, v_content, encode(sha256(convert_to(v_content::text, 'UTF8')), 'hex'), prof.version_no,
          prof.material_hash, public.tfai_ctx_user_id());
  PERFORM public.tfai_audit('PROPOSAL_CREATED', 'proposal:' || v_id, jsonb_build_object('kind', v_kind, 'version_no', 1));
  RETURN public.tfai_proposal_json(v_id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_revise(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  prof public.tfai_profile_version;
  v_content jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  pr := public.tfai_lock_proposal(p);
  IF pr.status NOT IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL', 'APPROVED_PENDING_POSTING') THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  v_content := public.tfai_content_from_input(p->'content', pr.kind);
  prof := public.tfai_profile_current(pr.company_id);
  INSERT INTO public.tfai_proposal_version (company_id, proposal_id, version_no, content, content_sha256, profile_version_no,
                                            profile_material_hash, created_by)
  VALUES (pr.company_id, pr.id, pr.current_version_no + 1, v_content, encode(sha256(convert_to(v_content::text, 'UTF8')), 'hex'),
          prof.version_no, prof.material_hash, public.tfai_ctx_user_id());
  IF pr.status = 'APPROVED_PENDING_POSTING' THEN  -- supersede, move to PROPOSED and advance the version together
    PERFORM public.tfai_validity_invalidate(pr.id, 'VERSION_CHANGED', 'version:' || (pr.current_version_no + 1), 'USER',
                                            public.tfai_ctx_user_id(), 'PROPOSED');
  ELSE
    UPDATE public.tfai_proposal SET status = 'PROPOSED', current_version_no = current_version_no + 1,
           lock_version = lock_version + 1 WHERE id = pr.id;
  END IF;
  PERFORM public.tfai_audit('PROPOSAL_REVISED', 'proposal:' || pr.id, jsonb_build_object('version_no', pr.current_version_no + 1));
  RETURN public.tfai_proposal_json(pr.id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_validate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  probs text[];
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  pr := public.tfai_lock_proposal(p);
  IF pr.status <> 'PROPOSED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  probs := public.tfai_proposal_problems(pr.id);
  IF cardinality(probs) = 0 THEN
    PERFORM public.tfai_set_status(pr.id, 'VALIDATED');
    PERFORM public.tfai_audit('PROPOSAL_VALIDATED', 'proposal:' || pr.id, '{}'::jsonb);
  END IF;
  RETURN public.tfai_proposal_json(pr.id) || jsonb_build_object('valid', cardinality(probs) = 0, 'problems', to_jsonb(probs));
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_submit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  pr := public.tfai_lock_proposal(p);
  IF pr.status <> 'VALIDATED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF cardinality(public.tfai_proposal_problems(pr.id)) > 0 THEN RAISE EXCEPTION 'E-VALIDATION' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_set_status(pr.id, 'PENDING_APPROVAL');
  PERFORM public.tfai_audit('PROPOSAL_SUBMITTED', 'proposal:' || pr.id, '{}'::jsonb);
  RETURN public.tfai_proposal_json(pr.id);
END
$fn$;

-- FC-05.05: the Owner's decision binds the exact version, content hash and profile material hash shown
CREATE FUNCTION public.tfai_tool_proposal_decide(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  v record;
  prof public.tfai_profile_version;
  v_dec text := coalesce(p->>'decision', '');
  v_mode text;
BEGIN
  PERFORM public.tfai_require('CONFIRM_PROPOSAL');
  pr := public.tfai_lock_proposal(p);
  SELECT mode INTO v_mode FROM public.tfai_instance WHERE id = 1;
  IF v_mode = 'QUARANTINED' THEN RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01'; END IF;
  IF pr.status <> 'PENDING_APPROVAL' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF v_dec NOT IN ('APPROVE', 'REJECT') THEN RAISE EXCEPTION 'E-INPUT-DECISION' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO v FROM public.tfai_proposal_version WHERE proposal_id = pr.id AND version_no = pr.current_version_no;
  prof := public.tfai_profile_current(pr.company_id);
  IF coalesce(p->>'version_no', '') <> pr.current_version_no::text OR coalesce(p->>'content_sha256', '') <> v.content_sha256 THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';  -- the Owner decided on a version that is no longer current
  END IF;
  IF v_dec = 'APPROVE' THEN
    IF cardinality(public.tfai_proposal_problems(pr.id)) > 0 THEN
      RAISE EXCEPTION '%', CASE WHEN 'OPEN_HIGH_EXCEPTION' = ANY (public.tfai_proposal_problems(pr.id)) THEN 'E-EXC-OPEN'
                               ELSE 'E-VALIDATION' END USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, decision, actor_id)
  VALUES (pr.company_id, pr.id, pr.current_version_no, v.content_sha256, prof.material_hash, v_dec, public.tfai_ctx_user_id());
  PERFORM public.tfai_set_status(pr.id, CASE WHEN v_dec = 'APPROVE' THEN 'APPROVED_PENDING_POSTING' ELSE 'REJECTED' END);
  PERFORM public.tfai_audit(CASE WHEN v_dec = 'APPROVE' THEN 'PROPOSAL_APPROVED' ELSE 'PROPOSAL_REJECTED' END,
                            'proposal:' || pr.id, jsonb_build_object('version_no', pr.current_version_no, 'content_sha256', v.content_sha256));
  RETURN public.tfai_proposal_json(pr.id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_withdraw(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  pr := public.tfai_lock_proposal(p);
  IF pr.created_by <> public.tfai_ctx_user_id() AND public.tfai_ctx_role() <> 'OWNER' THEN
    RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01';
  END IF;
  IF pr.status NOT IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL') THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_set_status(pr.id, 'WITHDRAWN');
  PERFORM public.tfai_audit('PROPOSAL_WITHDRAWN', 'proposal:' || pr.id, '{}'::jsonb);
  RETURN public.tfai_proposal_json(pr.id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  j jsonb := public.tfai_proposal_json(public.tfai_uuid(p->>'proposal_id'));
BEGIN
  IF j IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN j || jsonb_build_object('problems', to_jsonb(public.tfai_proposal_problems((j->>'proposal_id')::uuid)));
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('proposals', coalesce(jsonb_agg(public.tfai_proposal_json(x.id) ORDER BY x.created_at DESC), '[]'))
    FROM (SELECT id, created_at FROM public.tfai_proposal WHERE p->>'status' IS NULL OR status = p->>'status'
           ORDER BY created_at DESC LIMIT 500) x
$fn$;

-- FC-05.07/05.09 recheck: why the current approval is not actionable (empty = actionable)
CREATE FUNCTION public.tfai_not_actionable(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  c record;
  v record;
  out text[] := '{}';
  v_mode text;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = p_id;
  IF pr.status <> 'APPROVED_PENDING_POSTING' THEN RETURN ARRAY['NOT_APPROVED']; END IF;
  SELECT * INTO c FROM public.tfai_confirmation WHERE proposal_id = pr.id AND decision = 'APPROVE'
     AND superseded_at IS NULL AND consumed_at IS NULL;
  SELECT * INTO v FROM public.tfai_proposal_version WHERE proposal_id = pr.id AND version_no = pr.current_version_no;
  IF c.id IS NULL OR c.version_no <> pr.current_version_no OR c.content_sha256 <> v.content_sha256 THEN
    out := out || 'CONFIRMATION_NOT_CURRENT'::text;
  ELSIF NOT public.tfai_is_active_member(pr.company_id, c.actor_id)
        OR NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = pr.company_id AND m.user_id = c.actor_id
                        AND m.status = 'ACTIVE' AND m.role = 'OWNER') THEN
    out := out || 'CONFIRMER_NOT_ACTIVE_OWNER'::text;
  END IF;
  IF c.profile_material_hash IS DISTINCT FROM (public.tfai_profile_current(pr.company_id)).material_hash THEN
    out := out || 'PROFILE_CHANGED'::text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE superseded_at IS NULL) THEN
    out := out || 'LEDGER_UNDESIGNATED'::text;
  END IF;
  IF (SELECT workspace_state FROM public.tfai_company WHERE id = pr.company_id) <> 'ACTIVE' THEN
    out := out || 'COMPANY_NOT_ACTIVE'::text;
  END IF;
  SELECT mode INTO v_mode FROM public.tfai_instance WHERE id = 1;
  IF v_mode <> 'NORMAL' THEN out := out || ('INSTANCE_' || v_mode); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.status = 'OPEN' AND e.risk IN ('HIGH', 'CRITICAL')
               AND e.subject_id = ANY (public.tfai_proposal_subjects(pr.id))) THEN
    out := out || 'OPEN_HIGH_EXCEPTION'::text;
  END IF;
  RETURN out;
END
$fn$;

CREATE FUNCTION public.tfai_instructions(p_id uuid, p_actionable boolean) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'watermark', CASE WHEN p_actionable THEN NULL ELSE 'DRAFT — NOT APPROVED — DO NOT POST' END,
    'reference', CASE WHEN p_actionable THEN 'TFAI-' || p.id || '-v' || p.current_version_no END,
    'ledger', (SELECT jsonb_build_object('system_name', d.system_name, 'ledger_identity', d.ledger_identity)
                 FROM public.tfai_ledger_designation d WHERE d.superseded_at IS NULL),
    'transaction_type', p.kind, 'entry_date', v.content->'entry_date', 'lines', v.content->'lines',
    'memo', trim(coalesce(v.content->>'memo', '') || CASE WHEN p_actionable THEN ' TFAI-' || p.id || '-v' || p.current_version_no ELSE '' END))
    FROM public.tfai_proposal p JOIN public.tfai_proposal_version v
      ON v.company_id = p.company_id AND v.proposal_id = p.id AND v.version_no = p.current_version_no
   WHERE p.id = p_id
$fn$;

CREATE FUNCTION public.tfai_tool_posting_instructions(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'proposal_id');
  why text[];
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM 1 FROM public.tfai_proposal WHERE id = v_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  why := public.tfai_not_actionable(v_id);
  IF cardinality(why) > 0 THEN
    RAISE EXCEPTION '%', CASE WHEN why = ARRAY['LEDGER_UNDESIGNATED'] THEN 'E-LEDGER-UNDESIGNATED' ELSE 'E-NOT-ACTIONABLE' END
      USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));  -- human-readable; no posting API
END
$fn$;

CREATE FUNCTION public.tfai_tool_proposal_not_actionable(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('reasons', to_jsonb(public.tfai_not_actionable(public.tfai_uuid(p->>'proposal_id'))))
$fn$;

CREATE FUNCTION public.tfai_tool_draft_preview(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'proposal_id');
BEGIN
  PERFORM 1 FROM public.tfai_proposal WHERE id = v_id
     AND status NOT IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('preview', public.tfai_instructions(v_id, false));
END
$fn$;

CREATE FUNCTION public.tfai_tool_posting_attest(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  c record;
  d record;
  why text[];
  v_key text := btrim(coalesce(p->>'external_key', ''));
  v_att uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_require('RECORD_POSTING_ATTESTATION');
  pr := public.tfai_lock_proposal(p);
  why := public.tfai_not_actionable(pr.id);
  IF 'LEDGER_UNDESIGNATED' = ANY (why) THEN RAISE EXCEPTION 'E-LEDGER-UNDESIGNATED' USING ERRCODE = 'TFA01'; END IF;
  IF 'OPEN_HIGH_EXCEPTION' = ANY (why) THEN RAISE EXCEPTION 'E-EXC-OPEN' USING ERRCODE = 'TFA01'; END IF;
  IF cardinality(why) > 0 THEN RAISE EXCEPTION 'E-NOT-ACTIONABLE' USING ERRCODE = 'TFA01'; END IF;
  IF v_key = '' OR length(v_key) > 120 THEN RAISE EXCEPTION 'E-INPUT-KEY' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO c FROM public.tfai_confirmation WHERE proposal_id = pr.id AND decision = 'APPROVE'
     AND superseded_at IS NULL AND consumed_at IS NULL FOR UPDATE;
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE superseded_at IS NULL;
  BEGIN
    INSERT INTO public.tfai_posting_attestation (company_id, id, proposal_id, version_no, confirmation_id, designation_id,
                                                 ledger_identity, external_key, actor_id, note)
    VALUES (pr.company_id, v_att, pr.id, pr.current_version_no, c.id, d.id, d.ledger_identity, v_key,
            public.tfai_ctx_user_id(), left(coalesce(p->>'note', ''), 500));
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-ATTEST-KEY-USED' USING ERRCODE = 'TFA01';
  END;
  UPDATE public.tfai_confirmation SET consumed_at = now(), consumed_by_attestation_id = v_att WHERE id = c.id;
  PERFORM public.tfai_set_status(pr.id, 'POSTED_PENDING_VERIFICATION');
  PERFORM public.tfai_audit('POSTING_ATTESTED', 'proposal:' || pr.id,
                            jsonb_build_object('attestation_id', v_att, 'external_key', v_key, 'ledger_identity', d.ledger_identity));
  RETURN public.tfai_proposal_json(pr.id) || jsonb_build_object('attestation_id', v_att);  -- an attestation, not a claim of posting
END
$fn$;

-- ---------------------------------------------------------------- triggers
CREATE FUNCTION public.tfai_proposal_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.lock_version <> OLD.lock_version + 1 THEN RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01'; END IF;
  IF NEW.current_version_no <> OLD.current_version_no AND
     (NEW.current_version_no <> OLD.current_version_no + 1 OR NEW.status <> 'PROPOSED') THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN (
       ('PROPOSED', 'VALIDATED'), ('VALIDATED', 'PENDING_APPROVAL'), ('PENDING_APPROVAL', 'APPROVED_PENDING_POSTING'),
       ('PENDING_APPROVAL', 'REJECTED'), ('APPROVED_PENDING_POSTING', 'PENDING_APPROVAL'),
       ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION'), ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED'),
       ('VERIFIED_POSTED', 'RECONCILED'), ('PROPOSED', 'WITHDRAWN'), ('VALIDATED', 'WITHDRAWN'), ('PENDING_APPROVAL', 'WITHDRAWN'),
       ('VALIDATED', 'PROPOSED'), ('PENDING_APPROVAL', 'PROPOSED'), ('APPROVED_PENDING_POSTING', 'PROPOSED')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.status = 'PROPOSED' AND OLD.status <> 'PROPOSED' AND NEW.current_version_no = OLD.current_version_no THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- back to PROPOSED only with a new version
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_confirmation_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF OLD.superseded_at IS NOT NULL OR OLD.consumed_at IS NOT NULL OR OLD.decision <> 'APPROVE' THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';  -- set-once; history never changes (D1)
  END IF;
  RETURN NEW;
END
$fn$;

-- I-13 at COMMIT: APPROVED_PENDING_POSTING iff exactly one actionable confirmation for the current version
CREATE FUNCTION public.tfai_check_i13() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_pid uuid := (to_jsonb(NEW) ->> CASE WHEN TG_TABLE_NAME = 'tfai_proposal' THEN 'id' ELSE 'proposal_id' END)::uuid;
  pr public.tfai_proposal;
  n int;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = v_pid;
  SELECT count(*) INTO n FROM public.tfai_confirmation WHERE proposal_id = v_pid AND decision = 'APPROVE'
     AND superseded_at IS NULL AND consumed_at IS NULL AND version_no = pr.current_version_no;
  IF (pr.status = 'APPROVED_PENDING_POSTING') <> (n = 1)
     OR EXISTS (SELECT 1 FROM public.tfai_confirmation WHERE proposal_id = v_pid AND decision = 'APPROVE'
                   AND superseded_at IS NULL AND consumed_at IS NULL AND version_no <> pr.current_version_no) THEN
    RAISE EXCEPTION 'E-INVARIANT-I13' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_attestation_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_proposal p JOIN public.tfai_confirmation c ON c.proposal_id = p.id
   WHERE p.id = NEW.proposal_id AND p.status = 'APPROVED_PENDING_POSTING' AND p.current_version_no = NEW.version_no
     AND c.id = NEW.confirmation_id AND c.decision = 'APPROVE' AND c.superseded_at IS NULL AND c.consumed_at IS NULL
     AND c.version_no = NEW.version_no;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-ACTIONABLE' USING ERRCODE = 'TFA01'; END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_exception_proposal_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'PROPOSAL' THEN
    PERFORM 1 FROM public.tfai_proposal WHERE company_id = NEW.company_id AND id = NEW.subject_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  RETURN NEW;
END
$fn$;

-- FC-05.06 hooks: the triggering change and the cascade commit together or not at all
CREATE FUNCTION public.tfai_cascade_membership() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_reason text;
BEGIN
  IF OLD.role = 'OWNER' AND OLD.status = 'ACTIVE' AND (NEW.status <> 'ACTIVE' OR NEW.role <> 'OWNER') THEN
    v_reason := CASE WHEN NEW.status <> 'ACTIVE' THEN 'CONFIRMER_REVOKED' ELSE 'CONFIRMER_ROLE_CHANGED' END;
    FOR r IN SELECT c.proposal_id FROM public.tfai_confirmation c JOIN public.tfai_proposal p ON p.id = c.proposal_id
              WHERE c.company_id = NEW.company_id AND c.actor_id = NEW.user_id AND c.decision = 'APPROVE'
                AND c.superseded_at IS NULL AND c.consumed_at IS NULL ORDER BY c.proposal_id LOOP
      PERFORM public.tfai_validity_invalidate(r.proposal_id, v_reason, 'membership:' || NEW.id, 'USER',
                                              public.tfai_ctx_user_id());
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_cascade_account() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  IF OLD.is_active AND NOT NEW.is_active THEN
    FOR r IN SELECT proposal_id FROM public.tfai_confirmation WHERE actor_id = NEW.id AND decision = 'APPROVE'
              AND superseded_at IS NULL AND consumed_at IS NULL ORDER BY company_id, proposal_id LOOP
      PERFORM public.tfai_validity_invalidate(r.proposal_id, 'CONFIRMER_DEACTIVATED', 'account:' || NEW.id, 'OPERATOR', NULL);
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_cascade_exception() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  IF NEW.risk IN ('HIGH', 'CRITICAL') THEN
    FOR r IN SELECT id FROM public.tfai_proposal WHERE company_id = NEW.company_id AND status = 'APPROVED_PENDING_POSTING'
              ORDER BY id LOOP
      IF NEW.subject_id = ANY (public.tfai_proposal_subjects(r.id)) THEN
        PERFORM public.tfai_validity_invalidate(r.id, 'EXCEPTION_RAISED', 'exception:' || NEW.id, 'SYSTEM',
                                                NEW.raised_by_id);
      END IF;
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_profile_current', 'tfai_proposal_subjects', 'tfai_validity_invalidate',
                'tfai_content_from_input', 'tfai_proposal_problems', 'tfai_lock_proposal', 'tfai_proposal_json',
                'tfai_set_status', 'tfai_material_hash', 'tfai_profile_write', 'tfai_tool_profile_set', 'tfai_tool_profile_get',
                'tfai_tool_ledger_designate', 'tfai_tool_proposal_create', 'tfai_tool_proposal_revise',
                'tfai_tool_proposal_validate', 'tfai_tool_proposal_submit', 'tfai_tool_proposal_decide',
                'tfai_tool_proposal_withdraw', 'tfai_tool_proposal_get', 'tfai_tool_proposal_list', 'tfai_not_actionable',
                'tfai_instructions', 'tfai_tool_posting_instructions', 'tfai_tool_proposal_not_actionable',
                'tfai_tool_draft_preview', 'tfai_tool_posting_attest') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_proposal_transition(), public.tfai_exception_proposal_subject(), public.tfai_confirmation_transition(), public.tfai_check_i13(),
  public.tfai_attestation_guard(), public.tfai_cascade_membership(), public.tfai_cascade_account(),
  public.tfai_cascade_exception() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_proposal_transition(), public.tfai_exception_proposal_subject(), public.tfai_confirmation_transition(), public.tfai_check_i13(),
  public.tfai_attestation_guard(), public.tfai_cascade_membership(), public.tfai_cascade_account(),
  public.tfai_cascade_exception() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_proposal_transition BEFORE UPDATE ON public.tfai_proposal
  FOR EACH ROW EXECUTE FUNCTION public.tfai_proposal_transition();
CREATE TRIGGER tfai_confirmation_transition BEFORE UPDATE ON public.tfai_confirmation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_confirmation_transition();
CREATE CONSTRAINT TRIGGER tfai_proposal_i13 AFTER INSERT OR UPDATE ON public.tfai_proposal
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_i13();
CREATE CONSTRAINT TRIGGER tfai_confirmation_i13 AFTER INSERT OR UPDATE ON public.tfai_confirmation
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_i13();
CREATE TRIGGER tfai_attestation_guard BEFORE INSERT ON public.tfai_posting_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_attestation_guard();
CREATE TRIGGER tfai_cascade_membership AFTER UPDATE ON public.tfai_membership
  FOR EACH ROW EXECUTE FUNCTION public.tfai_cascade_membership();
CREATE TRIGGER tfai_cascade_account AFTER UPDATE OF is_active ON public.auth_user
  FOR EACH ROW EXECUTE FUNCTION public.tfai_cascade_account();
CREATE TRIGGER tfai_exception_proposal_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_proposal_subject();
CREATE TRIGGER tfai_cascade_exception AFTER INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_cascade_exception();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_proposal_transition(), public.tfai_exception_proposal_subject(), public.tfai_confirmation_transition(), public.tfai_check_i13(),
  public.tfai_attestation_guard(), public.tfai_cascade_membership(), public.tfai_cascade_account(),
  public.tfai_cascade_exception() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, description) VALUES
  ('profile_set', 'tfai_tool_profile_set', 'DENY_PROFILE_SET', NULL, NULL, false,
   'Owner: new company profile version (fiscal year end, fiscal period start, functional currency, tax registrations).'),
  ('profile_get', 'tfai_tool_profile_get', 'DENY_PROFILE_READ', NULL, NULL, true, 'Current profile and ledger designation.'),
  ('ledger_designate', 'tfai_tool_ledger_designate', 'DENY_LEDGER_DESIGNATE', NULL, NULL, false,
   'Owner: designate the external ledger (refused while approvals or postings are pending).'),
  ('proposal_create', 'tfai_tool_proposal_create', 'DENY_PROPOSAL_CREATE', NULL, NULL, false,
   'Create a proposal (v1, PROPOSED) for an economic event, sources or an adjustment.'),
  ('proposal_revise', 'tfai_tool_proposal_revise', 'DENY_PROPOSAL_REVISE', 'proposal', 'proposal_id', false,
   'New immutable version; an existing approval is superseded (reconfirmation required).'),
  ('proposal_validate', 'tfai_tool_proposal_validate', 'DENY_PROPOSAL_VALIDATE', 'proposal', 'proposal_id', false,
   'Deterministic checks; VALIDATED or the list of problems.'),
  ('proposal_submit', 'tfai_tool_proposal_submit', 'DENY_PROPOSAL_SUBMIT', 'proposal', 'proposal_id', false,
   'Submit a validated proposal for Owner approval.'),
  ('proposal_decide', 'tfai_tool_proposal_decide', 'DENY_PROPOSAL_DECIDE', 'proposal', 'proposal_id', false,
   'Owner: approve or reject the exact version and content hash shown.'),
  ('proposal_withdraw', 'tfai_tool_proposal_withdraw', 'DENY_PROPOSAL_WITHDRAW', 'proposal', 'proposal_id', false,
   'Creator or Owner: withdraw before approval.'),
  ('proposal_get', 'tfai_tool_proposal_get', 'DENY_PROPOSAL_READ', 'proposal', 'proposal_id', true, 'One proposal with problems.'),
  ('proposal_list', 'tfai_tool_proposal_list', 'DENY_PROPOSAL_READ', NULL, NULL, true, 'Proposals, optionally by status.'),
  ('posting_instructions', 'tfai_tool_posting_instructions', 'DENY_POSTING_INSTRUCTIONS', 'proposal', 'proposal_id', true,
   'Human-readable posting instructions with the reference token, only while the approval is actionable.'),
  ('proposal_not_actionable', 'tfai_tool_proposal_not_actionable', 'DENY_PROPOSAL_READ', 'proposal', 'proposal_id', true,
   'Reasons why the proposal is not actionable now.'),
  ('draft_preview', 'tfai_tool_draft_preview', 'DENY_PROPOSAL_READ', 'proposal', 'proposal_id', true,
   'Watermarked draft preview; never instructions.'),
  ('posting_attest', 'tfai_tool_posting_attest', 'DENY_POSTING_ATTEST', 'proposal', 'proposal_id', false,
   'Record that a member posted the approved version in the designated ledger (consumes the approval).');
