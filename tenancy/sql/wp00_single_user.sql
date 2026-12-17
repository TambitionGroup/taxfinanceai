-- WP-00 OR-13 cleanup: one user, one role (FSD 1.0 FU-35 and the D-04 disposition table; SET-002; scenario AT-078,
-- R1a milestone). Executed by tfai_migrator in the migration's transaction; data changes run as tfai_svc (the
-- membership and company tables force RLS and only tfai_svc may write them), DDL as the table owner.
--
-- Nothing is deleted except catalogue rows: membership, invitation, entitlement, provider-policy and settings-request
-- rows stay as history, and every converted row gets an audit event.

-- every instance transition serializes against the runtime write fence (this one included)
SELECT pg_advisory_xact_lock(public.tfai_backup_lock_key());

-- ------------------------------------------------------------------ 1. precondition and data conversion
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  v_members integer;
  v_active integer;
  r record;
BEGIN
  -- fail-closed (FU-35 item 1): an installation that already serves a second person stops here, unchanged
  SELECT count(DISTINCT m.user_id) INTO v_members FROM public.tfai_membership m WHERE m.status = 'ACTIVE';
  SELECT count(*) INTO v_active FROM public.auth_user u WHERE u.is_active;
  IF v_members > 1 OR v_active > 1 THEN
    RAISE EXCEPTION 'E-SECOND-USER' USING ERRCODE = 'TFA01',
      DETAIL = format('%s accounts hold ACTIVE memberships and %s accounts are active; one user per installation '
                      '(FSD 1.0 FU-35). Nothing was changed.', v_members, v_active),
      HINT = 'Before the upgrade, revoke the other accounts'' memberships and deactivate those accounts '
             '(release/upgrade.md, precondition P-3).';
  END IF;

  -- every membership becomes OWNER (D-04: roles frozen at OWNER); the former role is kept in the audit event
  FOR r IN SELECT m.id, m.company_id, m.user_id, m.role, m.status FROM public.tfai_membership m
            WHERE m.role <> 'OWNER' ORDER BY m.id LOOP
    UPDATE public.tfai_membership SET role = 'OWNER' WHERE id = r.id;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (r.company_id, NULL, 'SYSTEM', 'MEMBERSHIP_ROLE_FROZEN', 'membership:' || r.id,
            jsonb_build_object('user_id', r.user_id, 'from', r.role, 'to', 'OWNER', 'status', r.status,
                               'basis', 'FSD 1.0 FU-35, D-04'));
  END LOOP;

  -- a company created by the former company_create_client becomes ACTIVE for its creator (RV-06). A pending company
  -- that nobody holds an ACTIVE membership in stays as it is (history, reachable by no one).
  FOR r IN SELECT c.id FROM public.tfai_company c
            WHERE c.workspace_state = 'OWNER_PENDING'
              AND EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = c.id AND m.status = 'ACTIVE')
            ORDER BY c.id LOOP
    UPDATE public.tfai_company SET workspace_state = 'ACTIVE' WHERE id = r.id;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (r.id, NULL, 'SYSTEM', 'COMPANY_ACTIVATED_SINGLE_USER', 'company:' || r.id,
            jsonb_build_object('from', 'OWNER_PENDING', 'to', 'ACTIVE', 'basis', 'FSD 1.0 FU-35, D-04'));
  END LOOP;
END
$do$;
RESET ROLE;

-- ------------------------------------------------------------------ 2. authority frozen at OWNER
-- The mechanism stays (tfai_require, tfai_ctx_role and the role-checking policies); every action is the user's,
-- RECORD_CPA_CONCLUSION included (the single user records the CPA's conclusion).
UPDATE public.tfai_authority SET roles = '{OWNER}' WHERE roles <> '{OWNER}';
ALTER TABLE public.tfai_authority DROP CONSTRAINT tfai_authority_roles_check;
ALTER TABLE public.tfai_authority ADD CONSTRAINT tfai_authority_roles_check CHECK (roles = '{OWNER}'::text[]);

DROP POLICY tfai_cpa_conclusion_app_insert ON public.tfai_cpa_conclusion;
CREATE POLICY tfai_cpa_conclusion_app_insert ON public.tfai_cpa_conclusion FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));

-- ------------------------------------------------------------------ 3. removed tools (D-04)
-- Calls of these names return E-UNKNOWN-TOOL from the database and E-TOOL-UNKNOWN from the Worker. Their maintenance
-- locks go with the catalogue rows.
DELETE FROM public.tfai_tool
 WHERE name IN ('member_invite', 'invitation_accept', 'membership_change', 'member_list', 'company_create_client',
                'provider_policy_get', 'provider_policy_set');
UPDATE public.tfai_tool
   SET description = 'Record the CPA''s professional conclusion on a line (CPA_CONFIRMED); it confirms nothing else.'
 WHERE name = 'workpaper_conclude';
UPDATE public.tfai_tool
   SET description = 'Propose a profile or ledger designation change for the Owner to apply or decline.'
 WHERE name = 'settings_change_propose';
UPDATE public.tfai_tool
   SET description = 'Owner: produce the full export and keep an offboarding record; no data is erased.'
 WHERE name = 'company_offboard';

-- the functions stay defined (dormant) but the runtime role can no longer execute them; the provider policy stays
-- fixed at its current version (OD-053). tfai_tool_member_list stays executable: it is read-only and the full export
-- builds members.json with it (D-04 keeps members.json), but it is no longer a tool.
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION
  public.tfai_create_client_company(text, text, text, integer),
  public.tfai_invite_member(uuid, text, text, text, integer),
  public.tfai_accept_invitation(text),
  public.tfai_change_membership(uuid, bigint, text, text),
  public.tfai_tool_company_create_client(jsonb),
  public.tfai_tool_invitation_accept(jsonb),
  public.tfai_tool_member_invite(jsonb),
  public.tfai_tool_membership_change(jsonb),
  public.tfai_tool_provider_policy_get(jsonb),
  public.tfai_tool_provider_policy_set(jsonb)
FROM tfai_app, PUBLIC;
RESET ROLE;

-- ------------------------------------------------------------------ 4. settings requests cannot reach them
-- settings_change_propose and settings_change_decide stay until WP-01 replaces them with the settings forms; until
-- then they no longer accept or apply MEMBERSHIP or PROVIDER_POLICY requests. An open request of those kinds can
-- still be declined (history kept).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_tool_settings_change_propose(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('PROPOSE_SETTINGS_CHANGE');
  IF coalesce(p->>'kind', '') NOT IN ('PROFILE', 'LEDGER') THEN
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

CREATE OR REPLACE FUNCTION public.tfai_tool_settings_change_decide(p jsonb) RETURNS jsonb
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
  -- WP-00 (D-04): membership and provider-policy requests can only be declined
  IF p->>'decision' = 'APPLY' AND r.kind NOT IN ('PROFILE', 'LEDGER') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_lock_company_for_write();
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
  END CASE;
  UPDATE public.tfai_settings_change_request SET status = 'APPLIED', decided_by = public.tfai_ctx_user_id(),
         decided_at = now(), applied_ref = v_ref WHERE id = r.id;
  PERFORM public.tfai_audit('SETTINGS_CHANGE_APPLIED', 'settings_request:' || r.id,
                            jsonb_build_object('kind', r.kind, 'applied_ref', v_ref));
  RETURN public.tfai_settings_request_json(r.id) || jsonb_build_object('result', v_res);
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ------------------------------------------------------------------ 5. deferred backstops now
-- The conversions above queue the deferred owner backstops; they run here, so a failure names this step and the
-- constraint change that follows (ALTER TABLE tfai_membership) does not meet pending trigger events.
SET CONSTRAINTS ALL IMMEDIATE;

-- ------------------------------------------------------------------ 6. schema head 5
-- The tool catalogue changed: a Worker build is tested against head 5 (wrangler.toml SCHEMA_HEAD_MIN/MAX).
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 5;
UPDATE public.tfai_instance SET schema_head = 5;
