-- Corrections for TFAI-MVP-REV-CHATGPT-011 blocking findings S03R-01…S03R-07 (DEV-06C).
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers and policies by the table owner.

-- ================================================================ S03R-01 commit-time invariants
-- Owner-only (and attestation) inserts are bound to the authenticated actor, not only to the role
ALTER POLICY tfai_profile_version_app_insert ON public.tfai_profile_version
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND created_by = (SELECT public.tfai_ctx_user_id()));
ALTER POLICY tfai_ledger_designation_app_insert ON public.tfai_ledger_designation
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND designated_by = (SELECT public.tfai_ctx_user_id()));
ALTER POLICY tfai_confirmation_app_insert ON public.tfai_confirmation
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
ALTER POLICY tfai_skill_activation_app_insert ON public.tfai_skill_activation
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
ALTER POLICY tfai_provider_policy_app_insert ON public.tfai_provider_policy
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
ALTER POLICY tfai_posting_attestation_app_insert ON public.tfai_posting_attestation
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND actor_id = (SELECT public.tfai_ctx_user_id()));
-- validity events are written only by tfai_validity_invalidate (with their supersession), never directly
DROP POLICY tfai_validity_event_app_insert ON public.tfai_validity_event;
REVOKE INSERT ON public.tfai_validity_event FROM tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- I-04/I-05/I-06/I-13 at COMMIT, for every proposal touched through any of the four tables:
--  * APPROVED_PENDING_POSTING iff exactly one actionable APPROVE for the current version, whose
--    content hash is the version's and whose profile material hash is the current profile's;
--  * no actionable APPROVE for another version;
--  * POSTED_PENDING_VERIFICATION / VERIFIED_POSTED / RECONCILED only with an attestation of the
--    current version that consumed exactly its own confirmation of that version;
--  * REJECTED only with a REJECT confirmation of the current version;
--  * every consumed confirmation was consumed by an attestation of the same proposal and version
--    naming it; every superseded confirmation by a validity event of the same proposal and reason;
--  * every validity event superseded a confirmation of its proposal; every attestation consumed
--    its confirmation.
CREATE OR REPLACE FUNCTION public.tfai_check_i13() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_pid uuid := (to_jsonb(NEW) ->> CASE WHEN TG_TABLE_NAME = 'tfai_proposal' THEN 'id' ELSE 'proposal_id' END)::uuid;
  pr public.tfai_proposal;
  v public.tfai_proposal_version;
  n int;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = v_pid;
  SELECT * INTO v FROM public.tfai_proposal_version WHERE proposal_id = v_pid AND version_no = pr.current_version_no;
  -- REV-013 D01: count every actionable approval, then require its exact version, content and profile binding
  SELECT count(*) INTO n FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.decision = 'APPROVE'
     AND c.superseded_at IS NULL AND c.consumed_at IS NULL;
  IF (pr.status = 'APPROVED_PENDING_POSTING') <> (n = 1) OR n > 1
     OR EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.decision = 'APPROVE'
                   AND c.superseded_at IS NULL AND c.consumed_at IS NULL
                   AND (c.version_no <> pr.current_version_no OR c.content_sha256 <> v.content_sha256
                        OR c.profile_material_hash <> (public.tfai_profile_current(pr.company_id)).material_hash))
     -- REV-013 S03R-01: a consumed approval means a recorded posting: the proposal never leaves the posted states
     OR (pr.status NOT IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED') AND EXISTS (
           SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.consumed_at IS NOT NULL))
     OR (pr.status IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED') AND NOT EXISTS (
           SELECT 1 FROM public.tfai_posting_attestation a JOIN public.tfai_confirmation c
             ON c.company_id = a.company_id AND c.id = a.confirmation_id
            WHERE a.proposal_id = v_pid AND a.version_no = pr.current_version_no AND c.proposal_id = v_pid
              AND c.version_no = a.version_no AND c.decision = 'APPROVE' AND c.consumed_by_attestation_id = a.id
              AND c.content_sha256 = v.content_sha256))
     OR (pr.status = 'REJECTED' AND NOT EXISTS (
           SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.decision = 'REJECT'
              AND c.version_no = pr.current_version_no AND c.content_sha256 = v.content_sha256))
     OR EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.consumed_at IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_posting_attestation a
                                    WHERE a.company_id = c.company_id AND a.id = c.consumed_by_attestation_id
                                      AND a.proposal_id = c.proposal_id AND a.version_no = c.version_no
                                      AND a.confirmation_id = c.id))
     OR EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = v_pid AND c.superseded_at IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_validity_event e
                                    WHERE e.company_id = c.company_id AND e.id = c.superseded_by_event_id
                                      AND e.proposal_id = c.proposal_id AND e.reason = c.superseded_reason))
     OR EXISTS (SELECT 1 FROM public.tfai_validity_event e WHERE e.proposal_id = v_pid
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.company_id = e.company_id
                                     AND c.superseded_by_event_id = e.id AND c.proposal_id = e.proposal_id))
     OR EXISTS (SELECT 1 FROM public.tfai_posting_attestation a WHERE a.proposal_id = v_pid
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.company_id = a.company_id
                                     AND c.id = a.confirmation_id AND c.consumed_by_attestation_id = a.id)) THEN
    RAISE EXCEPTION 'E-INVARIANT-I13' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

GRANT EXECUTE ON FUNCTION public.tfai_check_i13() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE CONSTRAINT TRIGGER tfai_validity_event_i13 AFTER INSERT ON public.tfai_validity_event
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_i13();
CREATE CONSTRAINT TRIGGER tfai_posting_attestation_i13 AFTER INSERT ON public.tfai_posting_attestation
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_i13();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_check_i13() FROM tfai_migrator;
RESET ROLE;

-- ================================================================ S03R-03/S03R-04 schema
-- REV-013 S03R-07: the logical connection (session) that started a run
ALTER TABLE public.tfai_task_run ADD COLUMN initiated_connection uuid REFERENCES public.tfai_connection (id);
-- S03R-04: stable row identity (company-keyed hash of the unmasked row; legacy rows have none)
ALTER TABLE public.tfai_txn_line ADD COLUMN identity_sha256 text CHECK (identity_sha256 ~ '^[0-9a-f]{64}$');
CREATE INDEX tfai_txn_line_identity ON public.tfai_txn_line (company_id, account_id, identity_sha256);

-- S03R-03: the exception cascade (SECURITY DEFINER) reads the receipt behind a manual-record member
CREATE POLICY tfai_manual_record_svc_read ON public.tfai_manual_record FOR SELECT TO tfai_svc USING (true);
GRANT SELECT ON public.tfai_manual_record TO tfai_svc;

-- ================================================================ S03R-02 validity changes vs approval/attestation
-- One company-scoped advisory lock: approvals and attestations hold it shared for their whole
-- transaction (from before their checks); every change that can invalidate an approval or that
-- is forbidden while one is pending (material profile change, ledger designation, HIGH/CRITICAL
-- exception) holds it exclusively before its checks and cascade. Either order therefore sees the
-- other committed. Membership changes already serialize through the company row (C-01).
-- No transaction takes the shared lock and then the exclusive one.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_validity_lock_key(p_company uuid) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT hashtextextended('tfai-validity:' || p_company::text, 0)
$fn$;
REVOKE ALL ON FUNCTION public.tfai_validity_lock_key(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_validity_lock_key(uuid) TO tfai_app;

CREATE OR REPLACE FUNCTION public.tfai_tool_proposal_decide(p jsonb) RETURNS jsonb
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
  PERFORM pg_advisory_xact_lock_shared(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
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

CREATE OR REPLACE FUNCTION public.tfai_tool_posting_attest(p jsonb) RETURNS jsonb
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
  PERFORM pg_advisory_xact_lock_shared(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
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

CREATE OR REPLACE FUNCTION public.tfai_tool_profile_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb;
  v_start date;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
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

CREATE OR REPLACE FUNCTION public.tfai_profile_write(p_fields jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  prev public.tfai_profile_version;
  v_desig uuid;
  v_hash text;
  v_no integer;
  r record;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
  -- the previous version and the designation are read only after the lock (never a stale base)
  prev := public.tfai_profile_current(v_cid);
  v_desig := (SELECT id FROM public.tfai_ledger_designation WHERE company_id = v_cid AND superseded_at IS NULL);
  v_hash := public.tfai_material_hash(p_fields, v_desig);
  v_no := coalesce(prev.version_no, 0) + 1;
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

CREATE OR REPLACE FUNCTION public.tfai_tool_ledger_designate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  v_map uuid;
  m record;
  prof public.tfai_profile_version;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
  prof := public.tfai_profile_current(public.tfai_ctx_company_id());  -- read after the lock: rewritten below
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')) THEN
    RAISE EXCEPTION 'E-LEDGER-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'readback_key', '') NOT IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')
     OR lower(btrim(coalesce(p->>'ledger_identity', ''))) !~ '^[a-z0-9][a-z0-9._:-]{0,119}$'
     OR btrim(coalesce(p->>'system_name', '')) = '' THEN
    RAISE EXCEPTION 'E-INPUT-DESIGNATION' USING ERRCODE = 'TFA01';
  END IF;
  IF p->>'snapshot_mapping_id' IS NOT NULL THEN
    v_map := public.tfai_uuid(p->>'snapshot_mapping_id');
    SELECT * INTO m FROM public.tfai_csv_mapping WHERE id = v_map AND kind = 'LEDGER_SNAPSHOT';
    IF NOT FOUND THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    IF m.spec->>'entry_identity' = 'EXTERNAL_KEY' AND p->>'readback_key' <> 'LEDGER_ENTRY_ID' THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';  -- EXTERNAL_KEY identity only with entry IDs (D2-R)
    END IF;
  END IF;
  UPDATE public.tfai_ledger_designation SET superseded_at = now() WHERE superseded_at IS NULL;
  INSERT INTO public.tfai_ledger_designation (company_id, system_name, ledger_identity, readback_key, designated_by,
                                              snapshot_mapping_id)
  VALUES (public.tfai_ctx_company_id(), left(btrim(p->>'system_name'), 80), lower(btrim(p->>'ledger_identity')),
          p->>'readback_key', public.tfai_ctx_user_id(), v_map)
  RETURNING id INTO v_id;
  PERFORM public.tfai_profile_write(prof.fields);  -- the designation is part of the material hash
  PERFORM public.tfai_audit('LEDGER_DESIGNATED', 'designation:' || v_id,
                            jsonb_build_object('ledger_identity', lower(btrim(p->>'ledger_identity')), 'snapshot_mapping_id', v_map));
  RETURN jsonb_build_object('designation_id', v_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_cascade_exception() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  IF NEW.risk IN ('HIGH', 'CRITICAL') THEN
    PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(NEW.company_id));  -- S03R-02: wait for approvals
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

-- S03R-03: every evidence record the approval depends on is a subject: the receipt behind a manual-record
-- member and a BILL's unpaid evidence, not only statement lines and SOURCE members
CREATE OR REPLACE FUNCTION public.tfai_proposal_subjects(p_proposal uuid) RETURNS uuid[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT array_agg(DISTINCT x) FROM (
    SELECT p.id x FROM public.tfai_proposal p WHERE p.id = p_proposal
    UNION ALL SELECT p.economic_event_id FROM public.tfai_proposal p WHERE p.id = p_proposal AND p.economic_event_id IS NOT NULL
    UNION ALL SELECT m.member_id FROM public.tfai_proposal p JOIN public.tfai_event_member m
                ON m.company_id = p.company_id AND m.event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT r.source_id FROM public.tfai_proposal p JOIN public.tfai_event_member m
                ON m.company_id = p.company_id AND m.event_id = p.economic_event_id AND m.member_type = 'MANUAL_RECORD'
                JOIN public.tfai_manual_record r ON r.company_id = m.company_id AND r.id = m.member_id WHERE p.id = p_proposal
    UNION ALL SELECT l.statement_id FROM public.tfai_proposal p JOIN public.tfai_txn_line l
                ON l.company_id = p.company_id AND l.economic_event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT l.source_id FROM public.tfai_proposal p JOIN public.tfai_txn_line l
                ON l.company_id = p.company_id AND l.economic_event_id = p.economic_event_id WHERE p.id = p_proposal
    UNION ALL SELECT (jsonb_array_elements_text(v.content->'source_ids'))::uuid FROM public.tfai_proposal p
                JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                 AND v.version_no = p.current_version_no WHERE p.id = p_proposal
    UNION ALL SELECT (v.content->>'unpaid_evidence_source_id')::uuid FROM public.tfai_proposal p
                JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                 AND v.version_no = p.current_version_no
               WHERE p.id = p_proposal AND v.content->>'unpaid_evidence_source_id' IS NOT NULL) s
$fn$;

-- S03R-03: last day of the fiscal period that starts on p_start (the next fiscal year end on or after it;
-- a day past the month's end, such as 02-29 in a common year, falls on the month's last day)
CREATE FUNCTION public.tfai_fiscal_period_end(p_start date, p_fye text) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  mm int := split_part(p_fye, '-', 1)::int;
  dd int := split_part(p_fye, '-', 2)::int;
  y int := extract(year FROM p_start)::int;
  c date;
BEGIN
  FOR i IN 0..1 LOOP
    c := make_date(y + i, mm, 1);
    c := c + (least(dd, extract(day FROM (c + interval '1 month - 1 day'))::int) - 1);
    IF c >= p_start THEN RETURN c; END IF;
  END LOOP;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_proposal_problems(p_proposal uuid) RETURNS text[]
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
  IF pr.kind = 'BILL' AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = pr.company_id
                                        AND s.id = public.tfai_uuid(v.content->>'unpaid_evidence_source_id')) THEN
    out := out || 'UNPAID_EVIDENCE_MISSING'::text;  -- S03R-03: revalidated on the current version
  END IF;
  IF (v.content->>'entry_date')::date < (prof.fields->>'fiscal_period_start')::date
     OR (v.content->>'entry_date')::date > public.tfai_fiscal_period_end((prof.fields->>'fiscal_period_start')::date,
                                                                         prof.fields->>'fiscal_year_end') THEN
    out := out || 'DATE_OUTSIDE_FISCAL_PERIOD'::text;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.company_id = pr.company_id AND e.status = 'OPEN'
               AND e.risk IN ('HIGH', 'CRITICAL') AND e.subject_id = ANY (public.tfai_proposal_subjects(pr.id))) THEN
    out := out || 'OPEN_HIGH_EXCEPTION'::text;
  END IF;
  RETURN out;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_proposal_revise(p jsonb) RETURNS jsonb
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
  IF pr.kind = 'BILL' THEN  -- S03R-03: AP-004 holds for every version, not only the first
    PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(v_content->>'unpaid_evidence_source_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-UNPAID-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  END IF;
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


CREATE OR REPLACE FUNCTION public.tfai_tool_statement_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  src record;
  acct record;
  map record;
  spec jsonb;
  v_lines text[];
  v_header text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  v_start date;
  v_end date;
  v_open bigint;
  v_close bigint;
  v_sum numeric := 0;
  v_sid uuid;
  v_delim text;
  v_dec text;
  i int;
  n int := 0;
  v_raw text;
  v_amt bigint;
  v_side text;
  v_cur text;
  v_state text;
  v_functional text;
  prof public.tfai_profile_version;
  ih text[] := '{}';
  v_cr text;
  v_db text;
  v_c bigint;
  v_d bigint;
  v_desc text;
  v_ref text;
  v_cand uuid;
  d date[] := '{}';
  e text[] := '{}';
  a bigint[] := '{}';
  c text[] := '{}';
  ds text[] := '{}';
  rf text[] := '{}';
  v_dup uuid;
  r record;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = public.tfai_uuid(p->>'source_id') FOR UPDATE OF s;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.kind <> 'STATEMENT_CSV' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;  -- S03R-04
  SELECT * INTO acct FROM public.tfai_account WHERE id = public.tfai_uuid(p->>'account_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  -- S03R-04: line identity of one account is assigned by one import at a time (both dedup searches see
  -- each other's committed lines); the source row lock is taken first, then this account lock
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-account-lines:' || acct.id, 0));
  prof := public.tfai_profile_current(v_cid);  -- S03R-04: the company's current functional currency
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  v_functional := prof.fields->>'functional_currency';
  SELECT * INTO map FROM public.tfai_csv_mapping WHERE id = public.tfai_uuid(p->>'mapping_id') AND kind = 'STATEMENT';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.processing_state <> 'EXTRACTED' OR src.body IS NULL THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- re-import or no text: refused
  END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
  BEGIN
    v_start := (p->>'period_start')::date;
    v_end := (p->>'period_end')::date;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END;
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end THEN
    RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  v_open := public.tfai_parse_minor(p->>'opening', acct.currency);
  v_close := public.tfai_parse_minor(p->>'closing', acct.currency);
  spec := map.spec;
  v_delim := coalesce(spec->>'delimiter', ',');
  v_dec := coalesce(spec->>'decimal_separator', '.');
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  v_header := public.tfai_csv_fields(v_lines[1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR r IN SELECT key, value FROM jsonb_each_text(spec) WHERE key LIKE '%\_column' LOOP
    IF NOT col ? lower(btrim(r.value)) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  -- pass 1: parse every line and the balance; nothing is stored on any error
  FOR i IN 2 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
    v_cur := CASE WHEN spec ? 'currency_column' THEN upper(btrim(v_f[(col->>lower(spec->>'currency_column'))::int]))
                  ELSE acct.currency END;
    IF v_cur <> acct.currency THEN
      PERFORM 1 FROM public.tfai_currency WHERE code = v_cur;
      IF FOUND THEN RAISE EXCEPTION 'E-CURRENCY-MIX' USING ERRCODE = 'TFA01'; END IF;
      RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01';
    END IF;
    IF spec ? 'amount_column' THEN
      v_raw := replace(btrim(v_f[(col->>lower(spec->>'amount_column'))::int]), v_dec, '.');
      v_amt := public.tfai_parse_minor(v_raw, v_cur);
      v_side := CASE WHEN (v_amt >= 0) = (spec->>'positive_is' = 'CREDIT') THEN 'CREDIT' ELSE 'DEBIT' END;
      v_amt := abs(v_amt);
    ELSE
      -- S03R-04: the pair is one amount: exactly one side carries it, never negative, never both
      v_cr := btrim(v_f[(col->>lower(spec->>'credit_column'))::int]);
      v_db := btrim(v_f[(col->>lower(spec->>'debit_column'))::int]);
      IF v_cr = '' AND v_db = '' THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
      v_c := CASE WHEN v_cr = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_cr, v_dec, '.'), v_cur) END;
      v_d := CASE WHEN v_db = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_db, v_dec, '.'), v_cur) END;
      IF v_c < 0 OR v_d < 0 OR (v_c > 0 AND v_d > 0) THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
      v_side := CASE WHEN v_c > 0 THEN 'CREDIT' ELSE 'DEBIT' END;
      v_amt := v_c + v_d;
    END IF;
    CONTINUE WHEN v_amt = 0;
    d := d || public.tfai_parse_date(v_f[(col->>lower(spec->>'date_column'))::int], spec->>'date_format');
    e := e || public.tfai_effect_for(acct.kind, v_side);
    a := a || v_amt;
    c := c || v_cur;
    v_desc := btrim(v_f[(col->>lower(spec->>'description_column'))::int]);
    v_ref := CASE WHEN spec ? 'external_ref_column' THEN btrim(v_f[(col->>lower(spec->>'external_ref_column'))::int])
                  ELSE '' END;
    ds := ds || left(public.tfai_mask_digits(v_desc), 500);
    rf := rf || left(public.tfai_mask_digits(v_ref), 120);
    -- S03R-04: stable identity from the unmasked row, kept only as a company-keyed hash (never shown)
    ih := ih || encode(sha256(convert_to(concat_ws('|', 'tfai-line-v1', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                                                   v_amt, v_cur, v_desc, v_ref), 'UTF8')), 'hex');
    v_sum := v_sum + CASE e[cardinality(e)] WHEN 'INCREASE' THEN v_amt ELSE -v_amt END;
    IF abs(v_sum) > 1000000000000000 OR abs(v_open + v_sum) > 1000000000000000 THEN
      RAISE EXCEPTION 'E-AMT-RANGE' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  v_state := CASE WHEN v_open + v_sum = v_close THEN 'BALANCED' ELSE 'BALANCE_FAILED' END;
  INSERT INTO public.tfai_statement (company_id, account_id, source_id, mapping_id, period_start, period_end,
                                     opening_minor, closing_minor, computed_closing_minor, currency, balance_state,
                                     imported_by)
  VALUES (v_cid, acct.id, src.id, map.id, v_start, v_end, v_open, v_close, (v_open + v_sum)::bigint, acct.currency,
          v_state, public.tfai_ctx_user_id())
  RETURNING id INTO v_sid;
  -- pass 2: lines (FC-03.05, S03R-04). A line is linked as an exact duplicate, and never counted twice,
  -- only on evidence of the same row occurrence: the same original file (blob) imported into this account,
  -- the same row and the same row identity. Any other line with the same identity in another statement is
  -- kept as a distinct line and raised as a HIGH duplicate candidate for a person to decide.
  FOR i IN 1 .. cardinality(a) LOOP
    SELECT l.id INTO v_dup FROM public.tfai_txn_line l JOIN public.tfai_statement s
        ON s.company_id = l.company_id AND s.id = l.statement_id
      JOIN public.tfai_source_record o ON o.company_id = s.company_id AND o.id = s.source_id
     WHERE l.account_id = acct.id AND l.statement_id <> v_sid AND l.duplicate_of_id IS NULL
       AND l.identity_sha256 = ih[i] AND l.line_no = i AND o.blob_sha256 = src.blob_sha256
     ORDER BY s.imported_at, s.id LIMIT 1;
    IF NOT FOUND THEN v_dup := NULL; END IF;
    v_cand := NULL;
    IF v_dup IS NULL THEN
      SELECT l.id INTO v_cand FROM public.tfai_txn_line l JOIN public.tfai_statement s
          ON s.company_id = l.company_id AND s.id = l.statement_id
       WHERE l.account_id = acct.id AND l.statement_id <> v_sid AND l.duplicate_of_id IS NULL
         AND l.identity_sha256 = ih[i]
       ORDER BY s.imported_at, s.id, l.line_no LIMIT 1;
      IF NOT FOUND THEN v_cand := NULL; END IF;
    END IF;
    INSERT INTO public.tfai_txn_line (company_id, statement_id, account_id, source_id, line_no, posted_on, effect,
                                      amount_minor, currency, description, external_ref, duplicate_of_id, identity_sha256)
    VALUES (v_cid, v_sid, acct.id, src.id, i, d[i], e[i], a[i], c[i], ds[i], rf[i], v_dup, ih[i])
    RETURNING id INTO v_dup;
    IF v_cand IS NOT NULL THEN
      PERFORM public.tfai_exc_raise_system('DUPLICATE_CANDIDATE', 'HIGH', 'TXN_LINE', v_dup,
                                           jsonb_build_object('candidate_of', v_cand));
    END IF;
    n := n + 1;
  END LOOP;
  IF v_state = 'BALANCE_FAILED' THEN
    PERFORM public.tfai_exc_raise_system('BALANCE_FAILED', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('computed_closing_minor', v_open + v_sum, 'closing_minor', v_close));
  END IF;
  IF acct.currency <> v_functional THEN  -- FC-03.08: no functional-currency value without settlement evidence
    FOR r IN SELECT id FROM public.tfai_txn_line WHERE statement_id = v_sid AND duplicate_of_id IS NULL LOOP
      PERFORM public.tfai_exc_raise_system('FX_UNSUPPORTED', 'MEDIUM', 'TXN_LINE', r.id,
                                           jsonb_build_object('currency', acct.currency));
    END LOOP;
  END IF;
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
  PERFORM public.tfai_audit('STATEMENT_IMPORTED', 'statement:' || v_sid,
    jsonb_build_object('source_id', src.id, 'account_id', acct.id, 'lines', n, 'balance_state', v_state));
  RETURN jsonb_build_object('statement_id', v_sid, 'balance_state', v_state, 'computed_closing_minor', v_open + v_sum,
                            'lines', n);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_event_create(p_kind text, p_members jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := gen_random_uuid();
  x jsonb;
  m record;
  v_amount bigint;
  v_cur text;
  v_date date;
BEGIN
  IF jsonb_typeof(p_members) <> 'array' OR jsonb_array_length(p_members) = 0 THEN
    RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
  END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(p_members) LOOP
    IF jsonb_typeof(x) <> 'array' OR x->>0 NOT IN ('TXN_LINE', 'MANUAL_RECORD', 'SOURCE') THEN
      RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
    END IF;
    IF x->>0 = 'SOURCE' THEN
      PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(x->>1);
      IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
      CONTINUE;
    END IF;
    SELECT * INTO m FROM public.tfai_bank_member(x->>0, public.tfai_uuid(x->>1));
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF m.duplicate OR m.event_id IS NOT NULL THEN RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01'; END IF;
    IF v_amount IS NULL THEN
      v_amount := m.amount; v_cur := m.currency; v_date := m.on_date;
    ELSIF m.currency <> v_cur THEN  -- S03R-04: one event, one currency and one amount
      RAISE EXCEPTION 'E-CURRENCY-MIX' USING ERRCODE = 'TFA01';
    ELSIF m.amount <> v_amount THEN
      RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  IF v_amount IS NULL THEN RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_economic_event (company_id, id, kind, amount_minor, currency, event_date, confirmed_by)
  VALUES (public.tfai_ctx_company_id(), v_id, p_kind, v_amount, v_cur, v_date, public.tfai_ctx_user_id());
  BEGIN
    FOR x IN SELECT * FROM jsonb_array_elements(p_members) LOOP
      INSERT INTO public.tfai_event_member (company_id, event_id, member_type, member_id, added_by)
      VALUES (public.tfai_ctx_company_id(), v_id, x->>0, (x->>1)::uuid, public.tfai_ctx_user_id());
      IF x->>0 = 'TXN_LINE' THEN
        UPDATE public.tfai_txn_line SET economic_event_id = v_id WHERE id = (x->>1)::uuid;
      END IF;
    END LOOP;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01';  -- a member belongs to one event
  END;
  PERFORM public.tfai_audit('EVENT_CONFIRMED', 'event:' || v_id, jsonb_build_object('kind', p_kind, 'members', p_members));
  RETURN v_id;
END
$fn$;


CREATE OR REPLACE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_exception_subject WHERE type = NEW.subject_type;
    IF NOT FOUND OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT jsonb_object_keys(NEW.evidence_refs) LOOP
      IF k NOT IN ('media_type', 'reason', 'rules', 'text_sha256', 'note', 'computed_closing_minor', 'closing_minor',
                   'currency', 'difference_minor', 'snapshot_id', 'attestation_id', 'readback_id', 'fields',
                   'run_id', 'failure_code', 'candidate_of') THEN  -- S03R-04 duplicate candidate
        RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
      END IF;
    END LOOP;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'fields' AND jsonb_typeof(NEW.evidence_refs -> 'fields') <> 'array')
       OR (NEW.evidence_refs ? 'candidate_of' AND public.tfai_uuid(NEW.evidence_refs ->> 'candidate_of') IS NULL)
       OR (NEW.evidence_refs ? 'text_sha256'
           AND (NEW.evidence_refs ->> 'text_sha256') !~ '^[0-9a-f]{64}$') THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.resolution_reason <> '' OR NEW.resolution_evidence <> '' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF NEW.assignee_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id)
     AND NOT public.tfai_is_active_member(NEW.company_id, NEW.assignee_id) THEN
    RAISE EXCEPTION 'E-INPUT-ASSIGNEE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;


-- S03R-05: the parsed text of a machine-readable source is its original: same hash as the blob, same
-- size, and the stored body still hashes to its key (fails closed for legacy placeholder text)
CREATE FUNCTION public.tfai_source_csv_check(p_source uuid) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_source_record s
    JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
    JOIN public.tfai_source_blob b ON b.company_id = s.company_id AND b.sha256 = s.blob_sha256
   WHERE s.id = p_source AND s.kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT') AND s.extracted_text_sha256 = s.blob_sha256
     AND encode(sha256(convert_to(t.body, 'UTF8')), 'hex') = t.sha256
     AND octet_length(convert_to(t.body, 'UTF8')) = b.size_bytes AND t.char_count = length(t.body);
  IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

CREATE FUNCTION public.tfai_source_text_check() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.sha256 <> encode(sha256(convert_to(NEW.body, 'UTF8')), 'hex') OR NEW.char_count <> length(NEW.body) THEN
    RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01';  -- content-addressed: the key is the body's hash
  END IF;
  RETURN NEW;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_source_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_sha text := lower(coalesce(p->>'sha256', ''));
  v_size bigint;
  v_name text := public.tfai_clean_filename(p->>'filename');
  v_media text := lower(coalesce(p->>'media_type', ''));
  v_kind text := coalesce(p->>'kind', '');
  v_text text := p->>'text';
  v_fail text := left(coalesce(p->>'extraction_failed_reason', ''), 200);
  v_key text;
  v_identity text;
  v_related uuid;
  v_text_sha text;
  v_ok boolean;
  v_id uuid;
  v_found record;
  v_scan jsonb;
  k text;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF v_sha !~ '^[0-9a-f]{64}$' OR coalesce(p->>'size_bytes', '') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-INPUT-FILE' USING ERRCODE = 'TFA01';
  END IF;
  v_size := (p->>'size_bytes')::bigint;
  IF v_size < 1 OR v_size > 20 * 1024 * 1024 THEN
    RAISE EXCEPTION 'E-FMT-SIZE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_media !~ '^[a-z]+/[a-z0-9.+-]+$' THEN
    RAISE EXCEPTION 'E-INPUT-FILE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_kind = '' THEN
    v_kind := CASE WHEN v_media = 'text/csv' THEN 'STATEMENT_CSV' ELSE 'DOCUMENT' END;
  END IF;
  IF v_kind NOT IN ('DOCUMENT', 'STATEMENT_CSV', 'LEDGER_SNAPSHOT', 'INVOICE_ARTIFACT', 'MANUAL_ATTACHMENT') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  -- FC-02.01 completeness: text is accepted whole or the extraction fails; never truncated.
  v_ok := v_text IS NOT NULL AND btrim(v_text) <> ''
          AND v_media IN ('text/csv', 'text/plain', 'application/pdf', 'image/jpeg', 'image/png');
  IF v_ok AND length(v_text) > 20 * 1024 * 1024 THEN
    v_ok := false;
    v_fail := 'text exceeds extraction budget';
  ELSIF NOT v_ok AND v_fail = '' THEN
    v_fail := CASE WHEN v_text IS NULL OR btrim(v_text) = '' THEN 'no text extracted' ELSE 'unsupported format' END;
  END IF;

  -- S03R-05: a machine-readable statement or ledger snapshot is authoritative only as its original bytes:
  -- its text must be those bytes exactly (hash and size); AI-read or reconstructed text is never accepted
  IF v_kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT') AND v_text IS NOT NULL
     AND (encode(sha256(convert_to(v_text, 'UTF8')), 'hex') <> v_sha OR octet_length(convert_to(v_text, 'UTF8')) <> v_size) THEN
    RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01';
  END IF;

  -- L0: identity assignment within this company (docs/design/TFAI_C01_Lock_Protocol.md)
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || v_cid, 0));
  SELECT id INTO v_related FROM public.tfai_source_record WHERE blob_sha256 = v_sha ORDER BY uploaded_at, id LIMIT 1;
  IF FOUND THEN
    v_identity := 'EXACT_DUPLICATE';
  ELSE
    SELECT id INTO v_related FROM public.tfai_source_record WHERE original_filename = v_name
     ORDER BY uploaded_at DESC, id DESC LIMIT 1;
    v_identity := CASE WHEN FOUND THEN 'CHANGED' ELSE 'UNIQUE' END;
  END IF;

  v_key := v_cid || '/' || substr(v_sha, 1, 2) || '/' || v_sha;
  INSERT INTO public.tfai_source_blob (company_id, sha256, size_bytes, storage_key, created_at)
  VALUES (v_cid, v_sha, v_size, v_key, now()) ON CONFLICT DO NOTHING;
  SELECT size_bytes, storage_key INTO v_found FROM public.tfai_source_blob WHERE company_id = v_cid AND sha256 = v_sha;
  IF v_found.size_bytes <> v_size OR v_found.storage_key <> v_key THEN
    RAISE EXCEPTION 'E-BLOB-INTEGRITY' USING ERRCODE = 'TFA01';
  END IF;

  IF v_ok THEN
    -- a verbatim text original is stored as is; text derived from a document is masked (T03-12)
    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    IF v_text_sha <> v_sha THEN
      v_text := public.tfai_mask_digits(v_text);
      v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    END IF;
    INSERT INTO public.tfai_source_text (company_id, sha256, body, char_count)
    VALUES (v_cid, v_text_sha, v_text, length(v_text)) ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                         uploaded_at, identity_state, related_source_id, kind, processing_state,
                                         evidence_state, state_version, extracted_text_sha256, extractor_version)
  VALUES (gen_random_uuid(), v_cid, v_sha, v_name, v_media, public.tfai_ctx_user_id(), clock_timestamp(), v_identity,
          v_related, v_kind, 'NEW', 'UNREVIEWED', 0, v_text_sha,
          left(coalesce(p->>'extractor', CASE WHEN v_ok THEN 'ai-host' ELSE '' END), 64))
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('SOURCE_UPLOADED', 'source:' || v_id,
    jsonb_build_object('sha256', v_sha, 'size', v_size, 'identity', v_identity, 'related_source_id', v_related,
                       'media_type', v_media, 'kind', v_kind));
  PERFORM public.tfai_source_set_state(v_id, 'processing', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END,
                                       0, CASE WHEN v_ok THEN 'extracted' ELSE v_fail END, 'SOURCE_EXTRACTED');
  IF NOT v_ok THEN
    PERFORM public.tfai_exc_raise_system('UNSUPPORTED_FORMAT', 'MEDIUM', 'SOURCE', v_id,
                                         jsonb_build_object('media_type', v_media, 'reason', v_fail));
  ELSE
    v_scan := public.tfai_scan(v_text);
    FOR k IN SELECT jsonb_object_keys(v_scan) LOOP
      PERFORM public.tfai_exc_raise_system(k, CASE WHEN k = 'BANK_DETAIL_CHANGE' THEN 'HIGH' ELSE 'MEDIUM' END,
                                           'SOURCE', v_id, jsonb_build_object('rules', v_scan -> k, 'text_sha256', v_text_sha));
    END LOOP;
  END IF;
  RETURN jsonb_build_object('source_id', v_id, 'identity', v_identity, 'related_source_id', v_related,
                            'processing', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END,
                            'storage_key', v_key);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_snapshot_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  src record;
  d public.tfai_ledger_designation;
  map public.tfai_csv_mapping;
  spec jsonb;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
  v_asof timestamptz;
  v_basis text := coalesce(p->>'coverage_basis', '');
  v_ev uuid;
  v_start date;
  v_end date;
  v_lines text[];
  v_header text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  v_delim text;
  v_dec text;
  v_hrows int;
  v_form text;
  v_key_ok boolean;
  v_identity text;
  v_snap uuid := gen_random_uuid();
  v_count int := 0;
  v_cur text;
  v_raw text;
  v_debit bigint;
  v_credit bigint;
  v_group text;
  v_ext text;
  v_acct text;
  v_inv_no text;
  i int;
  n int := 0;
  r record;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = public.tfai_uuid(p->>'source_id') FOR UPDATE OF s;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  IF src.processing_state <> 'EXTRACTED' OR src.body IS NULL THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one snapshot per source; no text: refused
  END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE superseded_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-LEDGER-UNDESIGNATED' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO map FROM public.tfai_csv_mapping WHERE id = d.snapshot_mapping_id AND kind = 'LEDGER_SNAPSHOT';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  spec := map.spec;
  BEGIN
    v_asof := (p->>'as_of')::timestamptz;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-SNAPSHOT-ASOF' USING ERRCODE = 'TFA01';
  END;
  IF v_asof IS NULL OR v_asof > src.uploaded_at THEN RAISE EXCEPTION 'E-SNAPSHOT-ASOF' USING ERRCODE = 'TFA01'; END IF;
  IF v_basis NOT IN ('EXPORT_HEADER', 'EVIDENCE_SOURCE', 'DECLARED') THEN
    RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  v_delim := coalesce(spec->>'delimiter', ',');
  v_dec := coalesce(spec->>'decimal_separator', '.');
  v_hrows := coalesce((spec->>'header_rows')::int, 0);
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  -- coverage period: export header via the mapping, a linked evidence source, or typed by the uploader
  IF v_basis = 'EXPORT_HEADER' THEN
    IF NOT spec ? 'period_start_label' THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01'; END IF;
    FOR i IN 1 .. least(v_hrows, cardinality(v_lines)) LOOP
      v_f := public.tfai_csv_fields(v_lines[i], v_delim);
      IF cardinality(v_f) >= 2 AND lower(btrim(v_f[1])) = lower(spec->>'period_start_label') THEN
        v_start := public.tfai_parse_date(btrim(v_f[2]), spec->>'date_format');
      ELSIF cardinality(v_f) >= 2 AND lower(btrim(v_f[1])) = lower(spec->>'period_end_label') THEN
        v_end := public.tfai_parse_date(btrim(v_f[2]), spec->>'date_format');
      END IF;
    END LOOP;
  ELSE
    BEGIN
      v_start := (p->>'period_start')::date;
      v_end := (p->>'period_end')::date;
    EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
    END;
    IF v_basis = 'EVIDENCE_SOURCE' THEN
      SELECT id INTO v_ev FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'coverage_evidence_source_id')
         AND id <> src.id;
      IF NOT FOUND THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01'; END IF;
    END IF;
  END IF;
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end OR v_end > (v_asof AT TIME ZONE 'UTC')::date + 1 THEN
    RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  IF cardinality(v_lines) <= v_hrows THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  v_header := public.tfai_csv_fields(v_lines[v_hrows + 1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR r IN SELECT key, value FROM jsonb_each_text(spec) WHERE key LIKE '%\_column' LOOP
    IF NOT col ? lower(btrim(r.value)) THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  END LOOP;
  -- form (D2-R): the readback key, a declared entry identity and the lines the comparison needs
  v_key_ok := CASE d.readback_key WHEN 'LEDGER_ENTRY_ID' THEN spec ? 'external_key_column' ELSE spec ? 'memo_column' END;
  v_identity := spec->>'entry_identity';
  IF v_identity IS NULL OR NOT v_key_ok
     OR (d.readback_key = 'TFAI_REFERENCE_IN_MEMO' AND v_identity <> 'GROUP_COLUMN')
     OR (v_identity = 'EXTERNAL_KEY' AND d.readback_key <> 'LEDGER_ENTRY_ID') THEN
    v_form := 'UNSUPPORTED';
  ELSIF spec ? 'account_column' AND spec ? 'debit_column' THEN
    v_form := 'JOURNAL_LINES';
  ELSIF spec ? 'invoice_number_column' AND spec ? 'invoice_total_column' THEN
    v_form := 'INVOICE_LIST';
  ELSE
    v_form := 'UNSUPPORTED';
  END IF;
  FOR i IN v_hrows + 2 .. cardinality(v_lines) LOOP
    IF btrim(v_lines[i]) <> '' THEN v_count := v_count + 1; END IF;
  END LOOP;
  INSERT INTO public.tfai_ledger_snapshot (company_id, id, designation_id, ledger_identity, readback_key, source_id,
    mapping_id, as_of, period_start, period_end, coverage_basis, coverage_evidence_source_id, uploaded_by, uploaded_at,
    imported_by, form, entry_identity, account_code_rule, row_count, source_identity_state)
  VALUES (v_cid, v_snap, d.id, d.ledger_identity, d.readback_key, src.id, map.id, v_asof, v_start, v_end, v_basis, v_ev,
          src.uploaded_by_id, src.uploaded_at, public.tfai_ctx_user_id(), v_form, v_identity,
          coalesce(spec->>'account_code_rule', 'EXACT'), v_count, src.identity_state);
  -- rows: any parse error aborts the whole import; nothing is truncated into a false key
  FOR i IN v_hrows + 2 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    n := n + 1;
    v_cur := CASE WHEN spec ? 'currency_column' THEN upper(btrim(v_f[(col->>lower(spec->>'currency_column'))::int]))
                  ELSE coalesce(prof.fields->>'functional_currency', 'CAD') END;
    PERFORM 1 FROM public.tfai_currency WHERE code = v_cur;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01'; END IF;
    v_group := CASE WHEN spec ? 'group_column' THEN nullif(btrim(v_f[(col->>lower(spec->>'group_column'))::int]), '') END;
    v_ext := CASE WHEN spec ? 'external_key_column'
                  THEN nullif(btrim(v_f[(col->>lower(spec->>'external_key_column'))::int]), '') END;
    v_acct := CASE WHEN spec ? 'account_column' THEN btrim(v_f[(col->>lower(spec->>'account_column'))::int]) END;
    v_inv_no := CASE WHEN spec ? 'invoice_number_column'
                     THEN nullif(btrim(v_f[(col->>lower(spec->>'invoice_number_column'))::int]), '') END;
    IF length(v_group) > 120 OR length(v_ext) > 120 OR length(v_acct) > 120 OR length(v_inv_no) > 60 THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
    v_debit := NULL;
    v_credit := NULL;
    IF spec ? 'debit_column' THEN
      v_raw := btrim(v_f[(col->>lower(spec->>'debit_column'))::int]);
      v_debit := CASE WHEN v_raw = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_raw, v_dec, '.'), v_cur) END;
      v_raw := btrim(v_f[(col->>lower(spec->>'credit_column'))::int]);
      v_credit := CASE WHEN v_raw = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_raw, v_dec, '.'), v_cur) END;
      IF v_debit < 0 OR v_credit < 0 THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
    END IF;
    v_raw := CASE WHEN spec ? 'memo_column' THEN v_f[(col->>lower(spec->>'memo_column'))::int] ELSE '' END;
    INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, row_no, entry_group_key, external_key, entry_date,
      account_code, debit_minor, credit_minor, currency, memo, memo_tokens, invoice_number, invoice_date,
      invoice_total_minor, invoice_tax_minor)
    VALUES (v_cid, v_snap, n, v_group, v_ext,
      public.tfai_parse_date(btrim(v_f[(col->>lower(spec->>'date_column'))::int]), spec->>'date_format'),
      v_acct, v_debit, v_credit, v_cur,
      left(public.tfai_mask_digits(btrim(v_raw)), 500),  -- tokens are read before masking
      public.tfai_memo_tokens(v_raw), v_inv_no,
      CASE WHEN spec ? 'invoice_date_column' THEN public.tfai_parse_date(
        btrim(v_f[(col->>lower(spec->>'invoice_date_column'))::int]), spec->>'date_format') END,
      CASE WHEN spec ? 'invoice_total_column' THEN public.tfai_parse_minor(
        replace(btrim(v_f[(col->>lower(spec->>'invoice_total_column'))::int]), v_dec, '.'), v_cur) END,
      CASE WHEN spec ? 'invoice_tax_column' THEN public.tfai_parse_minor(
        replace(btrim(v_f[(col->>lower(spec->>'invoice_tax_column'))::int]), v_dec, '.'), v_cur) END);
  END LOOP;
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
  PERFORM public.tfai_audit('SNAPSHOT_IMPORTED', 'snapshot:' || v_snap,
    jsonb_build_object('source_id', src.id, 'rows', n, 'form', v_form, 'as_of', v_asof, 'coverage_basis', v_basis,
                       'source_identity', src.identity_state));
  RETURN jsonb_build_object('snapshot_id', v_snap, 'form', v_form, 'row_count', n,
                            'fresh_source', src.identity_state <> 'EXACT_DUPLICATE',
                            'readbacks', public.tfai_readback_run(v_snap));
END
$fn$;


CREATE OR REPLACE FUNCTION public.tfai_readback_compute(p_attestation uuid, p_snapshot uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_posting_attestation;
  s public.tfai_ledger_snapshot;
  pr public.tfai_proposal;
  v public.tfai_proposal_version;
  base jsonb;
  own text;
  groups text[];
  v_entry_key text;
  carriers int[];
  rows_ int[];
  f text[] := '{}';
  rule text;
  keys text[];
  cur_ids text[];
  prior_ids text[];
  cur_ns text[];
  prior_ns text[];
  b record;
  spec_now jsonb;
BEGIN
  SELECT * INTO a FROM public.tfai_posting_attestation WHERE id = p_attestation;
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = p_snapshot;
  IF a.id IS NULL OR s.id IS NULL OR a.company_id <> s.company_id THEN RETURN NULL; END IF;
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = a.proposal_id;
  IF pr.status <> 'POSTED_PENDING_VERIFICATION' OR pr.current_version_no <> a.version_no
     OR a.ledger_identity <> s.ledger_identity THEN
    RETURN NULL;
  END IF;
  PERFORM 1 FROM public.tfai_ledger_designation WHERE id = s.designation_id AND superseded_at IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;  -- rows of a superseded designation are ignored
  SELECT * INTO v FROM public.tfai_proposal_version
   WHERE company_id = pr.company_id AND proposal_id = pr.id AND version_no = a.version_no;
  base := jsonb_build_object('proposal_id', pr.id, 'ledger_identity', s.ledger_identity,
                             'self_evidenced', s.uploaded_by = a.actor_id,
                             'mismatch_fields', '[]'::jsonb, 'matched_rows', '[]'::jsonb, 'entry_key', NULL);
  -- FC-04.04 fresh evidence for t = attested_at
  IF NOT (s.as_of > a.attested_at AND s.uploaded_at > a.attested_at AND s.source_identity_state <> 'EXACT_DUPLICATE') THEN
    RETURN base || '{"result": "STALE"}';
  END IF;
  -- form, and entry identity knowable for every row of the snapshot (D2-R)
  IF s.form <> 'JOURNAL_LINES'  -- INVOICE_LIST comparison arrives with the invoice module; never MATCH before
     OR (s.entry_identity = 'GROUP_COLUMN'
         AND EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND entry_group_key IS NULL))
     OR (s.entry_identity = 'EXTERNAL_KEY'
         AND EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND external_key IS NULL)) THEN
    RETURN base || '{"result": "UNSUPPORTED"}';
  END IF;
  own := 'TFAI-' || pr.id || '-v' || a.version_no;
  -- 1. carrier rows
  SELECT array_agg(row_no ORDER BY row_no) INTO carriers FROM public.tfai_ledger_row
   WHERE snapshot_id = s.id
     AND CASE WHEN s.readback_key = 'LEDGER_ENTRY_ID' THEN external_key = a.external_key ELSE own = ANY (memo_tokens) END;
  IF carriers IS NULL THEN
    RETURN base || '{"result": "NO_MATCH"}';
  END IF;
  -- 2. entry identity
  IF s.entry_identity = 'GROUP_COLUMN' THEN
    SELECT array_agg(DISTINCT entry_group_key ORDER BY entry_group_key) INTO groups
      FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (carriers);
    IF cardinality(groups) > 1 THEN
      RETURN base || '{"result": "DUPLICATE"}';  -- never combined
    END IF;
    v_entry_key := 'G:' || groups[1];
    SELECT array_agg(row_no ORDER BY row_no) INTO rows_ FROM public.tfai_ledger_row
     WHERE snapshot_id = s.id AND entry_group_key = groups[1];
  ELSE
    -- S03R-06: the entry is every row of the carriers' entry ID (memo mode included), never only the carriers
    SELECT array_agg(DISTINCT external_key ORDER BY external_key) INTO keys
      FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (carriers);
    IF cardinality(keys) > 1 THEN
      RETURN base || '{"result": "DUPLICATE"}';  -- never combined
    END IF;
    SELECT array_agg(row_no ORDER BY row_no) INTO rows_ FROM public.tfai_ledger_row
     WHERE snapshot_id = s.id AND external_key = keys[1];
  END IF;
  -- S03R-06: one stable identity per ledger entry, whatever the form: its entry ID when its rows carry one,
  -- otherwise its group. Every identity the entry shows is compared with every entry already verified.
  SELECT array_agg(DISTINCT external_key ORDER BY external_key) INTO keys
    FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_) AND external_key IS NOT NULL;
  v_entry_key := CASE WHEN a.external_key = ANY (keys) THEN 'K:' || a.external_key
                      WHEN keys IS NOT NULL THEN 'K:' || keys[1] ELSE 'G:' || groups[1] END;
  -- REV-013: an identity is its form, the export field it came from (its namespace) and its value; values of
  -- different fields are never compared as if they named the same thing
  SELECT m.spec INTO spec_now FROM public.tfai_csv_mapping m WHERE m.company_id = s.company_id AND m.id = s.mapping_id;
  cur_ns := ARRAY(SELECT 'K|' || lower(spec_now->>'external_key_column') WHERE keys IS NOT NULL)
            || ARRAY(SELECT 'G|' || lower(spec_now->>'group_column') WHERE s.entry_identity = 'GROUP_COLUMN');
  cur_ids := ARRAY(SELECT 'K|' || lower(spec_now->>'external_key_column') || '|' || k FROM unnest(keys) k)
             || ARRAY(SELECT 'G|' || lower(spec_now->>'group_column') || '|' || groups[1]
                       WHERE s.entry_identity = 'GROUP_COLUMN');
  base := base || jsonb_build_object('entry_key', v_entry_key);
  -- an entry already verified for another proposal; an earlier verification whose identity cannot be
  -- compared with this one (no common identity form) is never assumed to be another entry
  FOR b IN SELECT x.id, x.matched_rows FROM public.tfai_readback x
            WHERE x.company_id = s.company_id AND x.result = 'MATCH' AND x.ledger_identity = s.ledger_identity
              AND x.proposal_id <> pr.id ORDER BY x.id LOOP
    SELECT array_agg(DISTINCT q.ns || '|' || q.val), array_agg(DISTINCT q.ns) INTO prior_ids, prior_ns
      FROM public.tfai_ledger_row r
      JOIN public.tfai_ledger_snapshot sn ON sn.company_id = r.company_id AND sn.id = r.snapshot_id
      JOIN public.tfai_csv_mapping mp ON mp.company_id = sn.company_id AND mp.id = sn.mapping_id
     CROSS JOIN LATERAL (VALUES ('K|' || lower(mp.spec->>'external_key_column'), r.external_key),
                                ('G|' || lower(mp.spec->>'group_column'), r.entry_group_key)) q (ns, val)
     WHERE r.id IN (SELECT (m->>'ledger_row_id')::uuid FROM jsonb_array_elements(b.matched_rows) m)
       AND q.ns IS NOT NULL AND q.val IS NOT NULL;
    IF prior_ids && cur_ids THEN
      RETURN base || '{"result": "DUPLICATE"}';
    END IF;
    IF NOT coalesce(prior_ns && cur_ns, false) THEN
      RETURN base || '{"result": "UNSUPPORTED"}';  -- no identity of a common namespace: never assumed distinct
    END IF;
  END LOOP;
  -- 3. contradiction: another reference or another entry ID inside the entry, in either readback mode (S03R-06)
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id AND r.row_no = ANY (rows_)
               AND (EXISTS (SELECT 1 FROM unnest(r.memo_tokens) t WHERE t <> own)
                    OR (r.external_key IS NOT NULL AND r.external_key <> a.external_key))) THEN
    RETURN base || '{"result": "MISMATCH", "mismatch_fields": ["key"]}';
  END IF;
  -- 4. the complete entry against the approved version: exact, canonical, no tolerance
  rule := s.account_code_rule;
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_)
               AND entry_date <> (v.content->>'entry_date')::date) THEN
    f := f || 'entry_date'::text;
  END IF;
  IF (SELECT array_agg(DISTINCT currency ORDER BY currency) FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(DISTINCT upper(l->>'currency') ORDER BY upper(l->>'currency'))
                         FROM jsonb_array_elements(v.content->'lines') l) THEN
    f := f || 'currency'::text;
  END IF;
  IF (SELECT array_agg(public.tfai_account_canon(account_code, rule) ORDER BY public.tfai_account_canon(account_code, rule))
        FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(public.tfai_account_canon(l->>'account', rule) ORDER BY public.tfai_account_canon(l->>'account', rule))
                         FROM jsonb_array_elements(v.content->'lines') l) THEN
    f := f || 'account'::text;
  END IF;
  IF (SELECT array_agg(debit_minor || '/' || credit_minor ORDER BY debit_minor || '/' || credit_minor)
        FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM (
         SELECT CASE l->>'side' WHEN 'DEBIT' THEN (l->>'amount_minor') || '/0' ELSE '0/' || (l->>'amount_minor') END x
           FROM jsonb_array_elements(v.content->'lines') l) q) THEN
    f := f || 'amount'::text;
  END IF;
  IF (SELECT array_agg(x ORDER BY x) FROM (
        SELECT public.tfai_account_canon(account_code, rule) || '|' || debit_minor || '|' || credit_minor || '|' || currency x
          FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_)) q)
     IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM (
        SELECT public.tfai_account_canon(l->>'account', rule) || '|'
               || CASE l->>'side' WHEN 'DEBIT' THEN (l->>'amount_minor') || '|0' ELSE '0|' || (l->>'amount_minor') END
               || '|' || upper(l->>'currency') x
          FROM jsonb_array_elements(v.content->'lines') l) q) THEN
    f := f || 'lines'::text;
  END IF;
  IF cardinality(f) > 0 THEN
    RETURN base || jsonb_build_object('result', 'MISMATCH', 'mismatch_fields', to_jsonb(f));
  END IF;
  RETURN base || jsonb_build_object('result', 'MATCH', 'matched_rows',
    (SELECT jsonb_agg(jsonb_build_object('row_no', r.row_no, 'ledger_row_id', r.id) ORDER BY r.row_no)
       FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id AND r.row_no = ANY (rows_)));
END
$fn$;


-- S03R-07: the actual clock at the point of the check (after every lock wait), not transaction start
CREATE OR REPLACE FUNCTION public.tfai_clock() RETURNS timestamptz
LANGUAGE sql VOLATILE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT at FROM public.tfai_clock_override WHERE id = 1), clock_timestamp())
$fn$;

-- S03R-07: provider policy and skill activation changes (exclusive) serialize with run start and result
-- (shared, taken first in each); no transaction takes one and then the other
CREATE FUNCTION public.tfai_skill_lock_key(p_company uuid) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT hashtextextended('tfai-skill-policy:' || p_company, 0)
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_skill_activate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v public.tfai_skill_version;
  d jsonb;
BEGIN
  PERFORM public.tfai_require('ACTIVATE_SKILL');
  PERFORM pg_advisory_xact_lock(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = public.tfai_uuid(p->>'skill_version_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM 1 FROM public.tfai_skill_version WHERE skill_key = v.skill_key AND status = 'ACTIVE' FOR UPDATE;
  IF v.status <> 'DRAFT' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  d := public.tfai_skill_delta(v.id);
  IF coalesce(p->>'delta_sha256', '') <> encode(sha256(convert_to(d::text, 'UTF8')), 'hex') THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  UPDATE public.tfai_skill_version SET status = 'SUPERSEDED' WHERE skill_key = v.skill_key AND status = 'ACTIVE';
  INSERT INTO public.tfai_skill_activation (company_id, skill_version_id, spec_sha256, delta_sha256, actor_id)
  VALUES (v.company_id, v.id, v.spec_sha256, p->>'delta_sha256', public.tfai_ctx_user_id());
  UPDATE public.tfai_skill_version SET status = 'ACTIVE' WHERE id = v.id;
  PERFORM public.tfai_audit('SKILL_ACTIVATED', 'skill_version:' || v.id,
                            jsonb_build_object('key', v.skill_key, 'version_no', v.version_no, 'delta_sha256', p->>'delta_sha256'));
  RETURN jsonb_build_object('skill_version_id', v.id, 'status', 'ACTIVE', 'superseded', d->'prior_version_id');
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_provider_policy_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_no int;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  IF (p->>'paid_enabled')::boolean IS TRUE THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'allowed_providers') IS DISTINCT FROM 'array' OR jsonb_typeof(p->'allowed_categories') IS DISTINCT FROM 'array'
     OR NOT public.tfai_text_set(p->'allowed_providers') <@ ARRAY['MOCK_A', 'MOCK_B', 'OPENAI', 'CLAUDE']
     OR NOT public.tfai_text_set(p->'allowed_categories')
            <@ ARRAY['TRANSACTIONS', 'DESCRIPTIONS', 'COUNTERPARTY_NAMES', 'SOURCE_TEXT', 'AMOUNTS']
     OR coalesce(p->>'max_calls_per_task', '') !~ '^[0-9]{1,3}$'
     OR (p->>'max_calls_per_task')::int NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'E-INPUT-POLICY' USING ERRCODE = 'TFA01';
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_provider_policy;
  INSERT INTO public.tfai_provider_policy (company_id, version_no, allowed_providers, allowed_categories, max_calls_per_task,
                                           actor_id)
  VALUES (public.tfai_ctx_company_id(), v_no, public.tfai_text_set(p->'allowed_providers'),
          public.tfai_text_set(p->'allowed_categories'), (p->>'max_calls_per_task')::int, public.tfai_ctx_user_id());
  PERFORM public.tfai_audit('PROVIDER_POLICY_SET', 'policy:' || v_no,
    jsonb_build_object('providers', p->'allowed_providers', 'categories', p->'allowed_categories'));
  RETURN public.tfai_tool_provider_policy_get(p);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_start(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_task;
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  v_prov text := coalesce(p->>'provider', '');
  v_run uuid := gen_random_uuid();
  v_items jsonb := '{}'::jsonb;
  v_inputs jsonb := '[]'::jsonb;
  v_req jsonb;
  v_ref text;
  v_cats text[];
  v_epoch uuid;
  v_mode text;
  l record;
  i int := 0;
  v_now timestamptz;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO t FROM public.tfai_task WHERE id = public.tfai_uuid(p->>'task_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_task_recover(t.id) THEN
    SELECT * INTO t FROM public.tfai_task WHERE id = t.id;
  END IF;
  IF v_prov IN ('OPENAI', 'CLAUDE') THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;  -- D-05
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = t.skill_version_id;
  IF v.status <> 'ACTIVE' THEN RAISE EXCEPTION 'E-SKILL-INACTIVE' USING ERRCODE = 'TFA01'; END IF;
  pol := public.tfai_policy_current(t.company_id);
  IF pol.version_no IS NULL OR NOT v_prov = ANY (pol.allowed_providers)
     OR NOT v_prov = ANY (public.tfai_text_set(v.spec->'providers')) THEN
    RAISE EXCEPTION 'E-POL-PROVIDER' USING ERRCODE = 'TFA01';
  END IF;
  v_cats := public.tfai_text_set(v.spec->'data_categories');
  IF NOT v_cats <@ pol.allowed_categories THEN RAISE EXCEPTION 'E-POL-CATEGORY' USING ERRCODE = 'TFA01'; END IF;
  SELECT mode, instance_epoch INTO v_mode, v_epoch FROM public.tfai_instance WHERE id = 1;
  IF v_mode <> 'NORMAL' THEN RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01'; END IF;
  IF t.status = 'RUNNING' THEN RAISE EXCEPTION 'E-RUN-ACTIVE' USING ERRCODE = 'TFA01'; END IF;
  IF t.status NOT IN ('READY', 'PAUSED_FOR_HANDOFF') THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF t.budget_calls_used + 1 > t.budget_calls_max THEN RAISE EXCEPTION 'E-BUDGET' USING ERRCODE = 'TFA01'; END IF;
  -- FC-08.07 payload: current company only, permitted categories only, opaque refs, masked text
  FOR l IN SELECT x.* FROM unnest(t.input_line_ids) WITH ORDINALITY u(lid, n)
             JOIN public.tfai_txn_line x ON x.id = u.lid ORDER BY u.n LOOP
    i := i + 1;
    v_ref := 'L' || i;
    v_items := v_items || jsonb_build_object(v_ref, l.id);
    v_inputs := v_inputs || jsonb_strip_nulls(jsonb_build_object('item_ref', v_ref,
      'posted_on', CASE WHEN 'TRANSACTIONS' = ANY (v_cats) THEN to_jsonb(l.posted_on) END,
      'effect', CASE WHEN 'TRANSACTIONS' = ANY (v_cats) THEN to_jsonb(l.effect) END,
      'amount_minor', CASE WHEN 'AMOUNTS' = ANY (v_cats) THEN to_jsonb(l.amount_minor) END,
      'currency', CASE WHEN 'AMOUNTS' = ANY (v_cats) THEN to_jsonb(l.currency) END,
      'description', CASE WHEN 'DESCRIPTIONS' = ANY (v_cats) THEN to_jsonb(public.tfai_mask_digits(l.description)) END));
  END LOOP;
  v_req := jsonb_build_object('run_id', v_run,
    'company_ref', left(encode(sha256(convert_to(v_run::text || gen_random_uuid()::text, 'UTF8')), 'hex'), 32),
    'skill_spec_sha256', v.spec_sha256, 'output_schema', v.spec->>'output_schema',
    'inputs', jsonb_build_object('lines', v_inputs));
  IF length(v_req::text) > (v.spec#>>'{budget,max_input_chars}')::int THEN
    RAISE EXCEPTION 'E-BUDGET-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_now := public.tfai_clock();
  INSERT INTO public.tfai_task_run (company_id, id, task_id, provider, epoch, instance_epoch, skill_version_id, skill_spec_sha256,
                                    policy_version_no, initiated_by, initiated_connection, status, started_at, lease_expires_at,
                                    company_ref, payload_sha256, item_map)
  VALUES (t.company_id, v_run, t.id, v_prov, t.epoch, v_epoch, v.id, v.spec_sha256, pol.version_no, public.tfai_ctx_user_id(),
          public.tfai_ctx_connection_id(),
          'RUNNING', v_now, v_now + interval '5 minutes', v_req->>'company_ref',
          encode(sha256(convert_to(v_req::text, 'UTF8')), 'hex'), v_items);
  UPDATE public.tfai_task SET status = 'RUNNING', current_run_id = v_run, budget_calls_used = budget_calls_used + 1
   WHERE id = t.id;
  PERFORM public.tfai_audit('RUN_STARTED', 'task:' || t.id,
                            jsonb_build_object('run_id', v_run, 'provider', v_prov, 'items', i, 'policy_version_no', pol.version_no));
  RETURN jsonb_build_object('run_id', v_run, 'task_id', t.id, 'epoch', t.epoch,
    'lease_expires_at', v_now + interval '5 minutes', 'request', v_req);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_result(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
  t public.tfai_task;
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  v_epoch uuid;
  v_mode text;
  v_reason text;
  d jsonb;
  ids jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO t FROM public.tfai_task WHERE id = r.task_id FOR UPDATE;
  SELECT * INTO r FROM public.tfai_task_run WHERE id = r.id;
  IF r.status <> 'RUNNING' OR t.current_run_id IS DISTINCT FROM r.id THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'epoch', '') !~ '^[0-9]{1,9}$' OR (p->>'epoch')::int <> t.epoch OR r.epoch <> t.epoch THEN
    RAISE EXCEPTION 'E-EPOCH-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- strict: at the boundary the run is ABANDONED
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = r.company_id AND m.user_id = r.initiated_by AND m.status = 'ACTIVE' AND u.is_active) THEN
    v_reason := 'INITIATOR';
  ELSIF public.tfai_ctx_user_id() <> r.initiated_by
        OR public.tfai_ctx_connection_id() IS DISTINCT FROM r.initiated_connection THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';  -- REV-013: only the initiating session relays a live run
  END IF;
  SELECT mode, instance_epoch INTO v_mode, v_epoch FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = r.skill_version_id;
  pol := public.tfai_policy_current(r.company_id);
  v_reason := coalesce(v_reason,
    CASE WHEN v_epoch <> r.instance_epoch THEN 'INSTANCE_EPOCH'
         WHEN v_mode <> 'NORMAL' THEN 'QUARANTINE'
         WHEN v.status <> 'ACTIVE' OR v.spec_sha256 <> r.skill_spec_sha256 THEN 'SKILL_VERSION'
         WHEN pol.version_no IS NULL OR NOT r.provider = ANY (pol.allowed_providers)
              OR NOT public.tfai_text_set(v.spec->'data_categories') <@ pol.allowed_categories THEN 'POLICY' END);
  IF v_reason IS NOT NULL THEN
    PERFORM public.tfai_run_end(r.id, 'REJECTED_STALE', NULL, v_reason);
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'REJECTED_STALE', 'reason', v_reason);
  END IF;
  IF p ? 'error' THEN  -- provider error: no partial result
    PERFORM public.tfai_run_end(r.id, 'FAILED',
      CASE WHEN p->>'error' = 'E-PROVIDER-UNAVAILABLE' THEN 'PROVIDER_UNAVAILABLE' ELSE 'PROVIDER_ERROR' END, 'PROVIDER');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'PROVIDER');
  END IF;
  IF NOT public.tfai_skill_output_valid(p->'output', r.item_map, cardinality(t.input_line_ids)) THEN
    PERFORM public.tfai_run_end(r.id, 'FAILED', 'SKILL_OUTPUT_INVALID', 'SCHEMA');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'SKILL_OUTPUT_INVALID');
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- S03R-07: rechecked at the write boundary
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED');
  END IF;
  FOR d IN SELECT * FROM jsonb_array_elements(p->'output'->'drafts') LOOP
    ids := ids || to_jsonb(public.tfai_skill_write_draft(r, d));
  END LOOP;
  UPDATE public.tfai_task_run SET response_sha256 = encode(sha256(convert_to((p->'output')::text, 'UTF8')), 'hex')
   WHERE id = r.id;
  PERFORM public.tfai_run_end(r.id, 'SUCCEEDED', NULL, NULL);
  RETURN jsonb_build_object('run_id', r.id, 'accepted', true, 'run_status', 'SUCCEEDED', 'proposals', ids);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_fiscal_period_end(date, text), public.tfai_source_csv_check(uuid),
  public.tfai_source_text_check(), public.tfai_skill_lock_key(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_fiscal_period_end(date, text), public.tfai_source_csv_check(uuid),
  public.tfai_source_text_check(), public.tfai_skill_lock_key(uuid) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_source_text_check() TO tfai_migrator;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_source_text_check BEFORE INSERT ON public.tfai_source_text
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_text_check();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_source_text_check() FROM tfai_migrator;
RESET ROLE;
