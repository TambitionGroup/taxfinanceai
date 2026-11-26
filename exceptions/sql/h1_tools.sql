-- Architecture H-1: exceptions register as database tool functions (FC-09.01, 09.02, 09.04).
-- SECURITY INVOKER: called through tfai_api_call as tfai_app, so RLS and the B-08 policies and
-- triggers apply unchanged. Executed by tfai_migrator; functions owned by tfai_svc.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- System raise inside the caller's transaction (used by other modules' tools).
CREATE FUNCTION public.tfai_exc_raise_system(p_code text, p_risk text, p_subject_type text, p_subject_id uuid,
                                             p_refs jsonb DEFAULT '{}'::jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), public.tfai_ctx_company_id(), p_code, p_risk, p_subject_type, p_subject_id,
          coalesce(p_refs, '{}'::jsonb), 'SYSTEM', NULL, 'OPEN', now(), '', '')
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('EXCEPTION_RAISED', 'exception:' || v_id,
    jsonb_build_object('code', p_code, 'risk', p_risk, 'origin', 'SYSTEM',
                       'subject', lower(p_subject_type) || ':' || p_subject_id));
  RETURN v_id;
END
$fn$;

-- Member raise: catalogue codes a member may raise per subject type, with the catalogue risk.
CREATE FUNCTION public.tfai_exc_member_risk(p_subject_type text, p_code text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_subject_type = 'SOURCE' AND p_code = 'UNTRUSTED_REQUEST' THEN 'MEDIUM'
              WHEN p_subject_type = 'SOURCE' AND p_code = 'BANK_DETAIL_CHANGE' THEN 'HIGH' END
$fn$;

CREATE FUNCTION public.tfai_uuid(p_raw text) RETURNS uuid
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_raw ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN p_raw::uuid END
$fn$;

CREATE FUNCTION public.tfai_tool_exception_raise(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_type text := coalesce(p->>'subject_type', '');
  v_sid uuid := public.tfai_uuid(p->>'subject_id');
  v_code text := coalesce(p->>'code', '');
  v_note text := btrim(coalesce(p->>'note', ''));
  v_risk text;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  IF v_type <> 'SOURCE' OR v_sid IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  v_risk := public.tfai_exc_member_risk(v_type, v_code);
  IF v_risk IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-CODE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_note = '' OR length(v_note) > 1000 THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM 1 FROM public.tfai_source_record WHERE id = v_sid;  -- RLS: context company only
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), public.tfai_ctx_company_id(), v_code, v_risk, v_type, v_sid,
          jsonb_build_object('note', v_note), 'USER', public.tfai_ctx_user_id(), 'OPEN', now(), '', '')
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('EXCEPTION_RAISED', 'exception:' || v_id,
    jsonb_build_object('code', v_code, 'risk', v_risk, 'origin', 'USER', 'subject', 'source:' || v_sid));
  RETURN jsonb_build_object('exception_id', v_id, 'risk', v_risk);
END
$fn$;

-- Codes with a dedicated resolution path are refused here (MATCH_DIFFERENCE: FC-03.09, Owner).
CREATE FUNCTION public.tfai_tool_exception_resolve(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'exception_id');
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_evidence text := btrim(coalesce(p->>'evidence', ''));
  e record;
BEGIN
  PERFORM public.tfai_require('RESOLVE_EXCEPTION');
  SELECT * INTO e FROM public.tfai_exception WHERE id = v_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF e.risk IN ('HIGH', 'CRITICAL') THEN
    PERFORM public.tfai_require('RESOLVE_EXCEPTION_HIGH');
  END IF;
  IF e.code IN ('MATCH_DIFFERENCE') THEN
    RAISE EXCEPTION 'E-INPUT-CODE' USING ERRCODE = 'TFA01';
  END IF;
  IF e.status <> 'OPEN' THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF v_reason = '' THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  IF e.risk IN ('HIGH', 'CRITICAL') AND v_evidence = '' THEN
    RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01';
  END IF;
  UPDATE public.tfai_exception SET status = 'RESOLVED', resolved_by_id = public.tfai_ctx_user_id(),
         resolution_reason = left(v_reason, 2000), resolution_evidence = left(v_evidence, 2000)
   WHERE id = v_id;
  PERFORM public.tfai_audit('EXCEPTION_RESOLVED', 'exception:' || v_id,
                            jsonb_build_object('code', e.code, 'risk', e.risk));
  RETURN jsonb_build_object('exception_id', v_id, 'status', 'RESOLVED');
END
$fn$;

CREATE FUNCTION public.tfai_tool_exception_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('exceptions', coalesce(jsonb_agg(jsonb_build_object(
           'exception_id', e.id, 'code', e.code, 'risk', e.risk, 'status', e.status,
           'subject_type', e.subject_type, 'subject_id', e.subject_id, 'raised_by_kind', e.raised_by_kind,
           'raised_at', e.raised_at, 'resolution_reason', e.resolution_reason) ORDER BY e.status, e.raised_at DESC), '[]'))
    FROM (SELECT * FROM public.tfai_exception
           WHERE coalesce(p->>'status', 'OPEN') = 'ALL' OR status = coalesce(p->>'status', 'OPEN')
           ORDER BY status, raised_at DESC LIMIT 500) e
$fn$;

CREATE FUNCTION public.tfai_tool_history(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_rows jsonb;
  v_n int;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'actor_kind', a.actor_kind, 'actor_user_id', a.actor_user_id,
                                               'action', a.action, 'subject_ref', a.subject_ref, 'detail', a.detail)
                            ORDER BY a.id DESC), '[]'), count(*)
    INTO v_rows, v_n
    FROM (SELECT * FROM public.tfai_audit_event
           WHERE p->>'subject' IS NULL OR subject_ref = left(p->>'subject', 200)
           ORDER BY id DESC LIMIT 501) a;
  IF v_n > 500 THEN
    v_rows := v_rows - 500;
  END IF;
  RETURN jsonb_build_object('events', v_rows, 'limit', 500, 'truncated', v_n > 500);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_exc_raise_system(text, text, text, uuid, jsonb),
  public.tfai_exc_member_risk(text, text), public.tfai_uuid(text), public.tfai_tool_exception_raise(jsonb),
  public.tfai_tool_exception_resolve(jsonb), public.tfai_tool_exception_list(jsonb),
  public.tfai_tool_history(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_exc_raise_system(text, text, text, uuid, jsonb),
  public.tfai_exc_member_risk(text, text), public.tfai_uuid(text), public.tfai_tool_exception_raise(jsonb),
  public.tfai_tool_exception_resolve(jsonb), public.tfai_tool_exception_list(jsonb),
  public.tfai_tool_history(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, description) VALUES
  ('exception_list', 'tfai_tool_exception_list', 'DENY_EXCEPTION_READ', NULL, NULL, true,
   'List exceptions of the company (status OPEN, RESOLVED or ALL).'),
  ('exception_raise', 'tfai_tool_exception_raise', 'DENY_EXCEPTION_RAISE', 'source', 'subject_id', false,
   'Raise a catalogue exception on a source of the company, with a note.'),
  ('exception_resolve', 'tfai_tool_exception_resolve', 'DENY_EXCEPTION_RESOLVE', 'exception', 'exception_id', false,
   'Resolve an open exception with a reason; HIGH/CRITICAL need the Owner and evidence.'),
  ('history', 'tfai_tool_history', 'DENY_HISTORY_READ', NULL, NULL, true,
   'Company audit history, newest first, optionally for one subject (limit 500).');
