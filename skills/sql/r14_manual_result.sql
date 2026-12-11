-- TFAI-MVP-REV-CHATGPT-014 R14-B01: a manual response is bound to its run (response_source_id) and audited
-- (RUN_MANUAL_RESPONSE) only by the initiating user on the initiating connection of a live run with an active
-- initiator. Lease-expiry recovery (by any member with RUN_ACTIVE_SKILL) and the inactive-initiator rejection leave
-- the response unbound. The source eligibility rules (M-05) move into one function, applied by the manual result
-- tool before anything changes and again by the core when it binds; the core takes a manual run's output from the
-- bound source itself, so a direct call of the core (reachable by the runtime role) can neither bind an ineligible
-- source nor supply another output. Signatures, grants and the tool catalogue are unchanged; one new function.
-- Executed by tfai_migrator; functions owned by tfai_svc (as B-23).

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- M-05 / M-06: the output of an eligible response source of manual run p_run: the initiator's upload made after the
-- run started, its extracted text verbatim (the bytes), not used by another run. Refuses E-RUN-MANUAL-SOURCE
-- otherwise (E-NOT-FOUND for an unknown source). Returns the JSON object, or NULL when the text is not one (M-06).
CREATE FUNCTION public.tfai_manual_response_output(p_run uuid, p_source uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
  s record;
  v_out jsonb;
BEGIN
  SELECT * INTO r FROM public.tfai_task_run WHERE id = p_run;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT x.*, tx.body INTO s FROM public.tfai_source_record x
    LEFT JOIN public.tfai_source_text tx ON tx.company_id = x.company_id AND tx.sha256 = x.extracted_text_sha256
   WHERE x.id = p_source;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF s.company_id <> r.company_id OR s.uploaded_by_id <> r.initiated_by OR s.uploaded_at < r.started_at
     OR s.processing_state <> 'EXTRACTED'
     OR s.extracted_text_sha256 IS DISTINCT FROM s.blob_sha256 OR s.body IS NULL
     OR encode(sha256(convert_to(s.body, 'UTF8')), 'hex') <> s.blob_sha256
     OR EXISTS (SELECT 1 FROM public.tfai_task_run o WHERE o.response_source_id = s.id AND o.id <> r.id) THEN
    RAISE EXCEPTION 'E-RUN-MANUAL-SOURCE' USING ERRCODE = 'TFA01';  -- M-05: nothing changes
  END IF;
  BEGIN
    v_out := s.body::jsonb;
  EXCEPTION WHEN OTHERS THEN
    v_out := NULL;  -- M-06: not JSON, the run fails as invalid output
  END;
  IF jsonb_typeof(v_out) IS DISTINCT FROM 'object' THEN v_out := NULL; END IF;
  RETURN v_out;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_manual_response_output(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_manual_response_output(uuid, uuid) TO tfai_app;

CREATE OR REPLACE FUNCTION public.tfai_run_result_core(p jsonb, p_source uuid) RETURNS jsonb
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
  v_cp jsonb;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO t FROM public.tfai_task WHERE id = r.task_id FOR UPDATE;
  SELECT * INTO r FROM public.tfai_task_run WHERE id = r.id;
  v_cp := jsonb_build_object('checkpoint_version', r.checkpoint_version, 'revalidation', r.revalidation);
  -- §4.9: any write carrying an old epoch (or a run of an old epoch) is E-EPOCH-STALE
  IF coalesce(p->>'epoch', '') !~ '^[0-9]{1,9}$' OR (p->>'epoch')::int <> t.epoch OR r.epoch <> t.epoch THEN
    RAISE EXCEPTION 'E-EPOCH-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF r.status <> 'RUNNING' OR t.current_run_id IS DISTINCT FROM r.id THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF (r.provider = 'MANUAL') <> (p_source IS NOT NULL) THEN  -- B-23 M-04: each result path takes its own runs
    RAISE EXCEPTION 'E-RUN-MANUAL' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- strict: at the boundary the run is ABANDONED
    -- R14-B01: expiry recovery binds no response evidence (whoever relays it)
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED') || v_cp;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = r.company_id AND m.user_id = r.initiated_by AND m.status = 'ACTIVE' AND u.is_active) THEN
    v_reason := 'INITIATOR';  -- R14-B01: rejected below; the response stays unbound
  ELSIF public.tfai_ctx_user_id() <> r.initiated_by
        OR public.tfai_ctx_connection_id() IS DISTINCT FROM r.initiated_connection THEN  -- REV-013 port
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';  -- only the initiating user relays a live run (S03R-07)
  ELSIF p_source IS NOT NULL THEN
    -- R14-B01: the initiating user on the initiating connection of a live run: M-07 lineage, one response per run
    -- (M-05 f, unique key); the output is the bound source's own text (M-06), never a value the caller passed
    p := p || jsonb_build_object('output', public.tfai_manual_response_output(r.id, p_source));
    BEGIN
      UPDATE public.tfai_task_run SET response_source_id = p_source WHERE id = r.id;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'E-RUN-MANUAL-SOURCE' USING ERRCODE = 'TFA01';
    END;
    PERFORM public.tfai_audit('RUN_MANUAL_RESPONSE', 'task:' || t.id, jsonb_build_object('run_id', r.id, 'source_id', p_source));
  END IF;
  SELECT mode, instance_epoch INTO v_mode, v_epoch FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = r.skill_version_id;
  pol := public.tfai_policy_current(r.company_id);
  v_reason := coalesce(v_reason,
    CASE WHEN v_epoch <> r.instance_epoch THEN 'INSTANCE_EPOCH'
         WHEN v_mode = 'MAINTENANCE' OR public.tfai_company_quarantined(r.company_id) THEN 'QUARANTINE'
         WHEN v.status <> 'ACTIVE' OR v.spec_sha256 <> r.skill_spec_sha256 THEN 'SKILL_VERSION'
         WHEN pol.version_no IS NULL OR NOT r.provider = ANY (pol.allowed_providers)
              OR NOT public.tfai_text_set(v.spec->'data_categories') <@ pol.allowed_categories THEN 'POLICY' END);
  IF v_reason IS NOT NULL THEN
    PERFORM public.tfai_run_end(r.id, 'REJECTED_STALE', NULL, v_reason);
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'REJECTED_STALE', 'reason', v_reason) || v_cp;
  END IF;
  IF p ? 'error' THEN  -- provider error: no partial result
    PERFORM public.tfai_run_end(r.id, 'FAILED',
      CASE WHEN p->>'error' = 'E-PROVIDER-UNAVAILABLE' THEN 'PROVIDER_UNAVAILABLE' ELSE 'PROVIDER_ERROR' END, 'PROVIDER');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'PROVIDER') || v_cp;
  END IF;
  IF NOT public.tfai_skill_output_valid(p->'output', r.item_map, cardinality(t.input_line_ids)) THEN
    PERFORM public.tfai_run_end(r.id, 'FAILED', 'SKILL_OUTPUT_INVALID', 'SCHEMA');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'SKILL_OUTPUT_INVALID') || v_cp;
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
  RETURN jsonb_build_object('run_id', r.id, 'accepted', true, 'run_status', 'SUCCEEDED', 'proposals', ids) || v_cp;
END
$fn$;

-- B-23 M-04…M-07: the result of a MANUAL run is a JSON response the initiating user uploaded as a source after the
-- run started, with verbatim text, not used by another run; refused before anything changes, then the core.
CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_result_manual(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
  v_src uuid := public.tfai_uuid(p->>'source_id');
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07 order
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.provider <> 'MANUAL' THEN RAISE EXCEPTION 'E-RUN-MANUAL' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_manual_response_output(r.id, v_src);  -- M-05: an ineligible source changes nothing
  RETURN public.tfai_run_result_core(jsonb_build_object('run_id', r.id, 'epoch', p->'epoch'), v_src);
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
