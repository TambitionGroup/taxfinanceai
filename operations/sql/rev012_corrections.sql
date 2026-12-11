-- TFAI-MVP-REV-CHATGPT-012 corrections D06D-R01, R04 and R05 (DEV-06D).
-- R01: restore-time obligations; R04: offboarding serialization; R05: runtime vs Operator capability.

-- R01: the proposals pending posting or verification at restore, fixed in the restore transaction
CREATE TABLE public.tfai_restore_obligation (
  company_id uuid NOT NULL,
  backup_id uuid NOT NULL,
  proposal_id uuid NOT NULL,
  version_no integer NOT NULL,
  status_at_restore text NOT NULL CHECK (status_at_restore IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')),
  kind text NOT NULL CHECK (kind IN ('READBACK', 'POSTING_SEARCH')),
  token text NOT NULL,
  CHECK ((kind = 'POSTING_SEARCH') = (status_at_restore = 'APPROVED_PENDING_POSTING')),
  PRIMARY KEY (company_id, backup_id, proposal_id),
  FOREIGN KEY (company_id, backup_id) REFERENCES public.tfai_company_quarantine (company_id, backup_id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id)
);
ALTER TABLE public.tfai_restore_obligation ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_restore_obligation FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.tfai_restore_obligation FROM PUBLIC;
CREATE POLICY tfai_restore_obligation_app_select ON public.tfai_restore_obligation FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
GRANT SELECT ON public.tfai_restore_obligation TO tfai_app;  -- rows only from the restore command

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- R04: L1 (strong) for a tool that changes memberships of its company: FOR UPDATE, as every membership
-- change takes it (SECURITY DEFINER: row locks need UPDATE privilege, which the runtime does not have)
CREATE FUNCTION public.tfai_lock_company_for_membership() RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $lk$
BEGIN
  PERFORM 1 FROM public.tfai_company c WHERE c.id = public.tfai_ctx_company_id() FOR UPDATE;
END
$lk$;
REVOKE ALL ON FUNCTION public.tfai_lock_company_for_membership() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_lock_company_for_membership() TO tfai_app;

CREATE OR REPLACE FUNCTION public.tfai_tool_company_release(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q public.tfai_company_quarantine;
  d public.tfai_ledger_designation;
  s public.tfai_ledger_snapshot;
  spec jsonb;
  r record;
  v_earliest date;
  v_complete boolean;
  v_search boolean;
  v_res text;
  v_disp text;
  v_snap uuid;
  v_missing int := 0;
  checks jsonb := '[]'::jsonb;
  c record;
BEGIN
  PERFORM public.tfai_require('RELEASE_QUARANTINE');
  SELECT * INTO q FROM public.tfai_company_quarantine
   WHERE company_id = public.tfai_ctx_company_id() AND state = 'QUARANTINED' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  -- a usable fresh snapshot of the current designation's ledger
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE superseded_at IS NULL;
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = public.tfai_uuid(p->>'snapshot_id');
  SELECT min((v.content->>'entry_date')::date) INTO v_earliest
    FROM public.tfai_restore_obligation o JOIN public.tfai_proposal_version v
      ON v.company_id = o.company_id AND v.proposal_id = o.proposal_id AND v.version_no = o.version_no
   WHERE o.backup_id = q.backup_id;
  IF d.id IS NULL OR s.id IS NULL OR s.designation_id <> d.id
     OR NOT (s.as_of > q.restored_at AND s.uploaded_at > q.restored_at AND s.source_identity_state <> 'EXACT_DUPLICATE')
     OR s.form = 'UNSUPPORTED' OR s.entry_identity IS NULL
     OR s.coverage_basis NOT IN ('EXPORT_HEADER', 'EVIDENCE_SOURCE')
     OR s.period_start > coalesce(v_earliest, s.period_start) OR s.period_start > (q.backup_created_at AT TIME ZONE 'UTC')::date
     OR s.period_end < (q.restored_at AT TIME ZONE 'UTC')::date THEN
    RAISE EXCEPTION 'E-RELEASE-EVIDENCE' USING ERRCODE = 'TFA01';
  END IF;
  v_complete := public.tfai_snapshot_identity_complete(s.id);
  SELECT m.spec INTO spec FROM public.tfai_csv_mapping m WHERE m.id = s.mapping_id;
  v_search := v_complete AND spec ? 'memo_column';  -- a posting search needs the reference column
  -- (1) D06D-R01: proposals pending verification at restore (fixed at restore, whatever their status now):
  -- the readback of this snapshot, else the latest MATCH of a fresh post-restore snapshot of the same
  -- designation (a verification made during quarantine stays the evidence)
  FOR r IN SELECT o.proposal_id AS id FROM public.tfai_restore_obligation o
            WHERE o.backup_id = q.backup_id AND o.kind = 'READBACK' ORDER BY o.proposal_id LOOP
    v_res := NULL; v_snap := s.id;
    SELECT b.result INTO v_res FROM public.tfai_readback b WHERE b.proposal_id = r.id AND b.snapshot_id = s.id
     ORDER BY b.evaluated_at DESC LIMIT 1;
    IF v_res IS NULL OR v_res = 'UNSUPPORTED' OR NOT v_complete THEN
      v_res := NULL;
      SELECT b.snapshot_id INTO v_snap FROM public.tfai_readback b JOIN public.tfai_ledger_snapshot t ON t.id = b.snapshot_id
       WHERE b.proposal_id = r.id AND b.result = 'MATCH' AND t.designation_id = d.id
         AND t.as_of > q.restored_at AND t.uploaded_at > q.restored_at AND t.source_identity_state <> 'EXACT_DUPLICATE'
         AND public.tfai_snapshot_identity_complete(t.id)
       ORDER BY b.evaluated_at DESC LIMIT 1;
      IF v_snap IS NOT NULL THEN v_res := 'MATCH'; ELSE v_snap := s.id; END IF;
    END IF;
    IF v_res IS NULL THEN
      SELECT disposition INTO v_disp FROM public.tfai_release_disposition WHERE backup_id = q.backup_id AND proposal_id = r.id;
      IF v_disp IS NULL THEN v_missing := v_missing + 1; CONTINUE; END IF;
      v_res := 'DISPOSITION_' || v_disp;
      IF v_disp = 'POSTED_EXTERNALLY' THEN
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'disposition', v_disp));
      END IF;
    END IF;
    INSERT INTO public.tfai_release_check (company_id, backup_id, proposal_id, check_kind, result, snapshot_id)
    VALUES (q.company_id, q.backup_id, r.id, 'READBACK', v_res, v_snap);
    checks := checks || jsonb_build_object('proposal_id', r.id, 'check', 'READBACK', 'result', v_res);
  END LOOP;
  -- (2) D06D-R01: proposals approved at restore: search this snapshot for the reference token recorded at
  -- restore, whatever their status now (a later invalidation never removes the search); never assume absence
  FOR r IN SELECT o.proposal_id AS id, o.token FROM public.tfai_restore_obligation o
            WHERE o.backup_id = q.backup_id AND o.kind = 'POSTING_SEARCH' ORDER BY o.proposal_id LOOP
    IF v_search THEN
      v_res := CASE WHEN EXISTS (SELECT 1 FROM public.tfai_ledger_row l WHERE l.snapshot_id = s.id
                                   AND r.token = ANY (l.memo_tokens)) THEN 'FOUND' ELSE 'NOT_FOUND_IN_COVERAGE' END;
      IF v_res = 'FOUND' THEN  -- raised before any invalidation (step 4)
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id,
            'rows', (SELECT jsonb_agg(l.row_no ORDER BY l.row_no) FROM public.tfai_ledger_row l
                      WHERE l.snapshot_id = s.id AND r.token = ANY (l.memo_tokens))));
      END IF;
    ELSE
      SELECT disposition INTO v_disp FROM public.tfai_release_disposition WHERE backup_id = q.backup_id AND proposal_id = r.id;
      IF v_disp IS NULL THEN v_missing := v_missing + 1; CONTINUE; END IF;
      v_res := 'DISPOSITION_' || v_disp;
      IF v_disp = 'POSTED_EXTERNALLY' THEN
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'disposition', v_disp));
      END IF;
    END IF;
    INSERT INTO public.tfai_release_check (company_id, backup_id, proposal_id, check_kind, result, snapshot_id)
    VALUES (q.company_id, q.backup_id, r.id, 'POSTING_SEARCH', v_res, s.id);
    checks := checks || jsonb_build_object('proposal_id', r.id, 'check', 'POSTING_SEARCH', 'result', v_res);
  END LOOP;
  -- (3) any unevaluable check without a disposition: refused, nothing kept
  IF v_missing > 0 THEN RAISE EXCEPTION 'E-RELEASE-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  -- (4) every actionable pre-restore confirmation is invalidated (flagged ones included); consumed and
  -- REJECT confirmations and all posting facts stay unchanged (D1)
  FOR c IN SELECT DISTINCT x.id FROM public.tfai_proposal x JOIN public.tfai_confirmation f ON f.proposal_id = x.id
            WHERE x.status = 'APPROVED_PENDING_POSTING' AND f.decision = 'APPROVE' AND f.superseded_at IS NULL
              AND f.consumed_at IS NULL ORDER BY x.id LOOP
    PERFORM public.tfai_validity_invalidate(c.id, 'RESTORE_RELEASE', 'backup:' || q.backup_id, 'USER',
                                            public.tfai_ctx_user_id());
  END LOOP;
  -- (5) released; the instance leaves RESTORED_QUARANTINE with its last company
  UPDATE public.tfai_company_quarantine SET state = 'RELEASED', released_by = public.tfai_ctx_user_id(), released_at = now(),
         release_snapshot_id = s.id
   WHERE company_id = q.company_id AND backup_id = q.backup_id;
  PERFORM public.tfai_audit('COMPANY_RELEASED', 'company:' || q.company_id,
    jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'checks', jsonb_array_length(checks),
                       'instance_normal', public.tfai_instance_release_if_done()));
  RETURN jsonb_build_object('company_id', q.company_id, 'state', 'RELEASED', 'backup_id', q.backup_id,
                            'snapshot_id', s.id, 'checks', checks);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_company_offboard(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m record;
  revoked jsonb := '[]'::jsonb;
  v jsonb;
  v_id uuid;
BEGIN
  -- D06D-R04: L1 company lock before reading memberships, so a concurrent activation either commits
  -- first (and is revoked here) or waits for this transaction (and then sees the revoked state)
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM public.tfai_require('FULL_EXPORT');
  FOR m IN SELECT id FROM public.tfai_membership WHERE status = 'ACTIVE' AND role <> 'OWNER' ORDER BY id LOOP
    PERFORM public.tfai_change_membership(public.tfai_ctx_company_id(), m.id, 'REVOKE', NULL);
    revoked := revoked || to_jsonb(m.id);
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.tfai_membership WHERE status = 'ACTIVE' AND role <> 'OWNER') THEN
    RAISE EXCEPTION 'E-OFFBOARD-INCOMPLETE' USING ERRCODE = 'TFA01';  -- postcondition
  END IF;
  v := public.tfai_full_export();
  INSERT INTO public.tfai_offboarding (company_id, actor_id, revoked, export_sha256)
  VALUES (public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), revoked, public.tfai_sha256_text(v->>'SHA256SUMS'))
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('COMPANY_OFFBOARDED', 'company:' || public.tfai_ctx_company_id(),
                            jsonb_build_object('offboarding_id', v_id, 'revoked', revoked));
  RETURN jsonb_build_object('offboarding_id', v_id, 'revoked', revoked, 'export', v);
END
$fn$;

-- R05: the runtime start check learns counts only; the full inventory is the Operator's
CREATE FUNCTION public.tfai_blob_store_check(p_disk jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'registered', count(*),
    'missing', count(*) FILTER (WHERE NOT coalesce(p_disk, '{}'::jsonb) ? b.storage_key::text),
    'mismatch', count(*) FILTER (WHERE coalesce(p_disk, '{}'::jsonb) ? b.storage_key::text
                                   AND (p_disk->b.storage_key::text->>0 IS DISTINCT FROM b.sha256::text
                                        OR (p_disk->b.storage_key::text->>1)::bigint IS DISTINCT FROM b.size_bytes)))
    FROM public.tfai_source_blob b
$fn$;
REVOKE ALL ON FUNCTION public.tfai_blob_store_check(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_blob_store_check(jsonb) TO tfai_app;
REVOKE EXECUTE ON FUNCTION public.tfai_op_blob_inventory() FROM tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_op_blob_inventory() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
