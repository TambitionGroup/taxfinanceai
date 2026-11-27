-- B-18 profile versions with stale flags and settings change requests (FSD 0.3 FC-01.10, 01.15, §3.1).
-- Stale = prepared under a profile version whose material fields (material_hash) differ from the
-- current profile's. Members propose settings changes; only the Owner applies (through the real
-- setting function, in the same transaction) or declines.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

CREATE TABLE public.tfai_settings_change_request (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('PROFILE', 'LEDGER', 'PROVIDER_POLICY', 'MEMBERSHIP')),
  payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object' AND length(payload::text) <= 4000),
  proposed_by bigint NOT NULL REFERENCES public.auth_user (id),
  proposed_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'APPLIED', 'DECLINED')),
  decided_by bigint REFERENCES public.auth_user (id),
  decided_at timestamptz,
  applied_ref jsonb,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  CHECK ((status = 'OPEN') = (decided_by IS NULL) AND (decided_by IS NULL) = (decided_at IS NULL)),
  CHECK ((status = 'APPLIED') = (applied_ref IS NOT NULL))
);
ALTER TABLE public.tfai_settings_change_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_settings_change_request FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_settings_change_request_app_select ON public.tfai_settings_change_request FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_settings_change_request_app_insert ON public.tfai_settings_change_request FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND proposed_by = (SELECT public.tfai_ctx_user_id())
              AND status = 'OPEN');
CREATE POLICY tfai_settings_change_request_app_update ON public.tfai_settings_change_request FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER')
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
REVOKE ALL ON public.tfai_settings_change_request FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_settings_change_request TO tfai_app;
GRANT UPDATE (status, decided_by, decided_at, applied_ref) ON public.tfai_settings_change_request TO tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- prepared under a profile version whose material fields differ from the current profile's
CREATE FUNCTION public.tfai_profile_stale(p_company uuid, p_version_no integer) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (SELECT material_hash FROM public.tfai_profile_version WHERE company_id = p_company AND version_no = p_version_no)
         IS DISTINCT FROM (public.tfai_profile_current(p_company)).material_hash
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_proposal_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('proposal_id', p.id, 'kind', p.kind, 'status', p.status, 'economic_event_id', p.economic_event_id,
           'adjusts_proposal_id', p.adjusts_proposal_id, 'version_no', p.current_version_no, 'lock_version', p.lock_version,
           'content', v.content, 'content_sha256', v.content_sha256, 'profile_material_hash', v.profile_material_hash,
           'origin', p.origin, 'created_by', p.created_by, 'profile_version_no', v.profile_version_no,
           -- FC-01.10 / T10-04: prepared under a profile whose material fields have since changed
           'stale', p.status IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL', 'APPROVED_PENDING_POSTING')
                    AND v.profile_material_hash IS DISTINCT FROM (public.tfai_profile_current(p.company_id)).material_hash,
           'actionable_confirmation', EXISTS (SELECT 1 FROM public.tfai_confirmation c WHERE c.proposal_id = p.id
              AND c.decision = 'APPROVE' AND c.superseded_at IS NULL AND c.consumed_at IS NULL))
    FROM public.tfai_proposal p JOIN public.tfai_proposal_version v
      ON v.company_id = p.company_id AND v.proposal_id = p.id AND v.version_no = p.current_version_no
   WHERE p.id = p_id
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_profile_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
BEGIN
  RETURN jsonb_build_object('version_no', prof.version_no, 'fields', prof.fields, 'material_hash', prof.material_hash,
    'created_at', prof.created_at, 'created_by', prof.created_by,
    'material_changed', prof.material_hash IS DISTINCT FROM (SELECT material_hash FROM public.tfai_profile_version
                          WHERE version_no = prof.version_no - 1),
    'designation', (SELECT jsonb_build_object('designation_id', id, 'system_name', system_name, 'ledger_identity', ledger_identity,
                      'readback_key', readback_key) FROM public.tfai_ledger_designation WHERE superseded_at IS NULL));
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_wp_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT', 'title', w.title, 'template_id', w.template_id,
    'template_sha256', w.template_sha256, 'profile_version_no', w.profile_version_no,
    'stale', public.tfai_profile_stale(w.company_id, w.profile_version_no),
    'period_start', w.period_start, 'period_end', w.period_end, 'created_by', w.created_by, 'created_at', w.created_at,
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', l.id, 'line_no', l.line_no, 'category', l.category,
                'description', l.description, 'amount_minor', l.amount_minor, 'currency', l.currency,
                'source_type', l.source_type, 'source_id', l.source_id, 'is_assumption', l.is_assumption,
                'assumption_text', l.assumption_text, 'tax_status', l.tax_status, 'supersedes_id', l.supersedes_id,
                'conclusions', (SELECT coalesce(jsonb_agg(jsonb_build_object('actor_id', c.actor_id, 'note', c.note, 'at', c.at)
                                  ORDER BY c.at), '[]') FROM public.tfai_cpa_conclusion c WHERE c.line_id = l.id))
                ORDER BY l.line_no), '[]')
                FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)))
    FROM public.tfai_workpaper w WHERE w.id = p_id
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_workpaper_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('workpapers', coalesce(jsonb_agg(jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT',
           'title', w.title, 'template_id', w.template_id, 'period_start', w.period_start, 'period_end', w.period_end,
           'stale', public.tfai_profile_stale(w.company_id, w.profile_version_no))
           ORDER BY w.created_at DESC), '[]'))
    FROM public.tfai_workpaper w
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_workpaper_export(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  w public.tfai_workpaper;
  c public.tfai_company;
  v_cur int;
  v_md text;
  v_csv text;
BEGIN
  PERFORM public.tfai_require('DRAFT_EXPORT');
  SELECT * INTO w FROM public.tfai_workpaper WHERE id = public.tfai_uuid(p->>'workpaper_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;
  v_cur := (public.tfai_profile_current(w.company_id)).version_no;
  v_md := '# DRAFT — ' || public.tfai_md_cell(w.title) || E'\n\n**DRAFT — NOT FILED — NOT TAX ADVICE**\n\n'
    || 'Company: ' || public.tfai_md_cell(c.legal_name) || ' (' || c.id || E')\n\n'
    || 'Template: ' || w.template_id || ' (' || w.template_sha256 || E')\n\n'
    || 'Profile version: ' || w.profile_version_no
    || CASE WHEN public.tfai_profile_stale(w.company_id, w.profile_version_no) THEN ' — STALE: current profile version is ' || v_cur ELSE '' END || E'\n\n'
    || 'Period: ' || w.period_start || ' to ' || w.period_end || E'\n\n## Lines\n\n'
    || E'| # | Category | Description | Amount (minor) | Currency | Source | Tax status |\n|---|---|---|---|---|---|---|\n'
    || coalesce((SELECT string_agg('| ' || l.line_no || ' | ' || public.tfai_md_cell(l.category) || ' | '
         || public.tfai_md_cell(l.description) || ' | ' || l.amount_minor || ' | ' || l.currency || ' | '
         || CASE WHEN l.source_id IS NOT NULL THEN l.source_type || ' ' || l.source_id ELSE 'ASSUMPTION' END || ' | '
         || l.tax_status || ' |', E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)), '')
    || E'\n\n## Assumptions\n\n'
    || coalesce((SELECT string_agg('- Line ' || l.line_no || ': ' || public.tfai_md_cell(l.assumption_text), E'\n'
         ORDER BY l.line_no) FROM public.tfai_workpaper_line l
         WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id) AND l.is_assumption), '- None')
    || E'\n\n## Unresolved\n\n'
    || coalesce((SELECT string_agg('- Line ' || l.line_no || ': ' || l.tax_status, E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l
         WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id) AND l.tax_status <> 'CPA_CONFIRMED'), '- None')
    || E'\n';
  v_csv := E'label,line_no,category,description,amount_minor,currency,source_type,source_id,is_assumption,assumption_text,tax_status\n'
    || coalesce((SELECT string_agg(concat_ws(',', '"DRAFT"', l.line_no, public.tfai_csv_cell(l.category),
         public.tfai_csv_cell(l.description), l.amount_minor, l.currency, public.tfai_csv_cell(l.source_type),
         public.tfai_csv_cell(l.source_id::text), l.is_assumption, public.tfai_csv_cell(l.assumption_text), l.tax_status),
         E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)), '') || E'\n';
  RETURN jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT', 'stale', public.tfai_profile_stale(w.company_id, w.profile_version_no),
                            'markdown', v_md, 'csv', v_csv);
END
$fn$;

CREATE FUNCTION public.tfai_settings_request_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('request_id', r.id, 'kind', r.kind, 'payload', r.payload, 'proposed_by', r.proposed_by,
           'proposed_at', r.proposed_at, 'status', r.status, 'decided_by', r.decided_by, 'decided_at', r.decided_at,
           'applied_ref', r.applied_ref)
    FROM public.tfai_settings_change_request r WHERE r.id = p_id
$fn$;

-- FC-01.15 any member proposes; nothing changes until the Owner applies
CREATE FUNCTION public.tfai_tool_settings_change_propose(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('PROPOSE_SETTINGS_CHANGE');
  IF coalesce(p->>'kind', '') NOT IN ('PROFILE', 'LEDGER', 'PROVIDER_POLICY', 'MEMBERSHIP') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  IF jsonb_typeof(p->'payload') IS DISTINCT FROM 'object' OR length((p->'payload')::text) > 4000
     OR (p->'payload') ? 'company_id' THEN
    RAISE EXCEPTION 'E-INPUT-PAYLOAD' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_settings_change_request (company_id, kind, payload, proposed_by)
  VALUES (public.tfai_ctx_company_id(), p->>'kind', p->'payload', public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('SETTINGS_CHANGE_PROPOSED', 'settings_request:' || v_id, jsonb_build_object('kind', p->>'kind'));
  RETURN public.tfai_settings_request_json(v_id);
END
$fn$;

-- FC-01.15 Owner decision. APPLY runs the real setting function in this transaction: its own
-- authority check and validation apply, and a refusal leaves the request OPEN.
CREATE FUNCTION public.tfai_tool_settings_change_decide(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_settings_change_request;
  v_res jsonb;
  v_ref jsonb;
  v_in jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  SELECT * INTO r FROM public.tfai_settings_change_request WHERE id = public.tfai_uuid(p->>'request_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.status <> 'OPEN' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'decision', '') NOT IN ('APPLY', 'DECLINE') THEN RAISE EXCEPTION 'E-INPUT-DECISION' USING ERRCODE = 'TFA01'; END IF;
  -- membership functions take the company lock themselves; every other kind is an ordinary writer
  IF NOT (r.kind = 'MEMBERSHIP' AND p->>'decision' = 'APPLY') THEN
    PERFORM public.tfai_lock_company_for_write();
  END IF;
  IF p->>'decision' = 'DECLINE' THEN
    UPDATE public.tfai_settings_change_request SET status = 'DECLINED', decided_by = public.tfai_ctx_user_id(),
           decided_at = now() WHERE id = r.id;
    PERFORM public.tfai_audit('SETTINGS_CHANGE_DECLINED', 'settings_request:' || r.id, jsonb_build_object('kind', r.kind));
    RETURN public.tfai_settings_request_json(r.id);
  END IF;
  v_in := r.payload || jsonb_build_object('company_id', r.company_id);
  CASE r.kind
    WHEN 'PROFILE' THEN
      v_res := public.tfai_tool_profile_set(v_in);
      v_ref := jsonb_build_object('version_no', v_res->'version_no');
    WHEN 'LEDGER' THEN
      v_res := public.tfai_tool_ledger_designate(v_in);
      v_ref := jsonb_build_object('designation_id', v_res->'designation_id',
                                  'profile_version_no', (public.tfai_profile_current(r.company_id)).version_no);
    WHEN 'PROVIDER_POLICY' THEN
      v_res := public.tfai_tool_provider_policy_set(v_in);
      v_ref := jsonb_build_object('version_no', v_res->'version_no');
    WHEN 'MEMBERSHIP' THEN
      IF r.payload->>'action' = 'INVITE' THEN
        v_res := public.tfai_tool_member_invite(v_in);
        v_ref := jsonb_build_object('action', 'INVITE', 'role', v_res->>'role');  -- the token is never stored
      ELSIF r.payload->>'action' IN ('REVOKE', 'CHANGE_ROLE') THEN
        v_res := public.tfai_tool_membership_change(v_in);
        v_ref := jsonb_build_object('action', r.payload->>'action', 'membership_id', v_res->'membership_id');
      ELSE
        RAISE EXCEPTION 'E-INPUT-PAYLOAD' USING ERRCODE = 'TFA01';
      END IF;
  END CASE;
  UPDATE public.tfai_settings_change_request SET status = 'APPLIED', decided_by = public.tfai_ctx_user_id(),
         decided_at = now(), applied_ref = v_ref WHERE id = r.id;
  PERFORM public.tfai_audit('SETTINGS_CHANGE_APPLIED', 'settings_request:' || r.id,
                            jsonb_build_object('kind', r.kind, 'applied_ref', v_ref));
  RETURN public.tfai_settings_request_json(r.id) || jsonb_build_object('result', v_res);
END
$fn$;

CREATE FUNCTION public.tfai_tool_settings_change_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('requests', coalesce(jsonb_agg(public.tfai_settings_request_json(r.id)
           ORDER BY r.proposed_at DESC, r.id) FILTER (WHERE p->>'status' IS NULL OR r.status = p->>'status'), '[]'))
    FROM public.tfai_settings_change_request r
$fn$;

-- OPEN → APPLIED | DECLINED once, by the deciding Owner now; APPLIED only with the real setting
-- created in this transaction
CREATE FUNCTION public.tfai_settings_change_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ok boolean;
BEGIN
  IF OLD.status <> 'OPEN' OR NEW.status NOT IN ('APPLIED', 'DECLINED') OR NEW.decided_by <> public.tfai_ctx_user_id()
     OR NEW.decided_at <> now() THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.status = 'APPLIED' THEN
    v_ok := CASE NEW.kind
      WHEN 'PROFILE' THEN EXISTS (SELECT 1 FROM public.tfai_profile_version WHERE company_id = NEW.company_id
                                    AND version_no = (NEW.applied_ref->>'version_no')::int AND created_at = now())
      WHEN 'LEDGER' THEN EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE company_id = NEW.company_id
                                   AND id = (NEW.applied_ref->>'designation_id')::uuid AND designated_at = now())
      WHEN 'PROVIDER_POLICY' THEN EXISTS (SELECT 1 FROM public.tfai_provider_policy WHERE company_id = NEW.company_id
                                            AND version_no = (NEW.applied_ref->>'version_no')::int AND at = now())
      WHEN 'MEMBERSHIP' THEN EXISTS (SELECT 1 FROM public.tfai_audit_event WHERE company_id = NEW.company_id
                                       AND actor_user_id = NEW.decided_by AND at >= now()  -- statement time
                                       AND action IN ('INVITATION_CREATED', 'MEMBERSHIP_REVOKED', 'MEMBERSHIP_ROLE_CHANGED'))
    END;
    IF NOT coalesce(v_ok, false) THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_profile_stale', 'tfai_proposal_json', 'tfai_tool_profile_get', 'tfai_wp_json',
                'tfai_tool_workpaper_list', 'tfai_tool_workpaper_export', 'tfai_settings_request_json',
                'tfai_tool_settings_change_propose', 'tfai_tool_settings_change_decide', 'tfai_tool_settings_change_list') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_settings_change_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_settings_change_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_settings_change_guard BEFORE UPDATE ON public.tfai_settings_change_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_settings_change_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_settings_change_guard() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              description) VALUES
  ('settings_change_propose', 'tfai_tool_settings_change_propose', 'DENY_SETTINGS_PROPOSE', NULL, NULL, false,
   'PROPOSE_SETTINGS_CHANGE', false,
   'Propose a profile, ledger designation, provider policy or membership change for the Owner to apply or decline.'),
  ('settings_change_decide', 'tfai_tool_settings_change_decide', 'DENY_SETTINGS_DECIDE', 'settings_request', 'request_id',
   false, 'MANAGE_SETTINGS', true,
   'Owner: apply a proposed settings change through the real setting function, or decline it.'),
  ('settings_change_list', 'tfai_tool_settings_change_list', 'DENY_SETTINGS_READ', NULL, NULL, true, NULL, false,
   'Settings change requests of the company with their status.');
