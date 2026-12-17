-- Reverse of WP-01 migration proposals/0004_wp01_settings: the R0 settings tools take their names back, the catalogue
-- rows return to their WP-00 values and the WP-01 settings objects are removed (developer and test use only).
DELETE FROM public.tfai_tool WHERE name IN ('settings_get', 'settings_submit', 'settings_confirm', 'settings_value_confirm');
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, description,
                              action, locks_company, quarantine_allowed, params) VALUES
  ('settings_change_decide', 'tfai_tool_settings_change_decide', true, 'DENY_SETTINGS_DECIDE', 'settings_request',
   'request_id', false, 'Owner: apply a proposed settings change through the real setting function, or decline it.',
   'MANAGE_SETTINGS', true, false, NULL),
  ('settings_change_propose', 'tfai_tool_settings_change_propose', true, 'DENY_SETTINGS_PROPOSE', NULL, NULL, false,
   'Propose a profile or ledger designation change for the Owner to apply or decline.', 'PROPOSE_SETTINGS_CHANGE',
   false, false, NULL);
UPDATE public.tfai_tool SET description = 'Settings change requests of the company with their status.'
 WHERE name = 'settings_change_list';
UPDATE public.tfai_tool SET description = 'Owner: new company profile version (fiscal year end, fiscal period start, '
       || 'functional currency, tax registrations).' WHERE name = 'profile_set';
UPDATE public.tfai_tool SET description = 'Register a bank, card or other account; only a masked identifier (last 4) '
       || 'is stored.' WHERE name = 'account_register';
UPDATE public.tfai_tool SET description = 'Owner: designate the external ledger (refused while approvals or postings '
       || 'are pending).' WHERE name = 'ledger_designate';
UPDATE public.tfai_tool SET description = 'Current profile and ledger designation.' WHERE name = 'profile_get';
UPDATE public.tfai_tool SET description = 'Record that a member posted the approved version in the designated ledger '
       || '(consumes the approval).' WHERE name = 'posting_attest';
UPDATE public.tfai_tool SET description = 'Companies where the caller has an ACTIVE membership, with the caller''s role '
       || '(company switcher).' WHERE name = 'company_list';
UPDATE public.tfai_tool SET description = 'Owner: switch an unfinished task to another permitted provider: the running '
       || 'run is rejected as stale, the task pauses with epoch + 1 and a checkpoint; budgets are kept; a new run starts '
       || 'only when a member starts it.' WHERE name = 'task_switch_provider';
UPDATE public.tfai_tool SET description = 'Member state change: UNRESOLVED to PROCESSED, or evidence quality, with a '
       || 'reason and the current version.' WHERE name = 'source_transition';
UPDATE public.tfai_tool SET description = 'Owner: the company''s full export in the result (tables as JSON Lines, members, '
       || 'README, SHA256SUMS, source hashes); approvals marked non-executable; secret scan first; nothing stored.'
 WHERE name = 'full_export';
UPDATE public.tfai_tool SET description = 'Custody status event: the Owner attests COMPLETE with an evidence source; any '
       || 'member records an INCOMPLETE gap.' WHERE name = 'custody_record';
UPDATE public.tfai_tool SET description = 'Write the result of a MANUAL run from the JSON response the initiating member '
       || 'uploaded as a source (same guards as task_run_result)' WHERE name = 'task_run_result_manual';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_tool_settings_get(jsonb), public.tfai_tool_settings_submit(jsonb),
  public.tfai_tool_settings_confirm(jsonb), public.tfai_tool_settings_value_confirm(jsonb),
  public.tfai_tool_profile_set(jsonb), public.tfai_tool_profile_get(jsonb), public.tfai_tool_account_register(jsonb),
  public.tfai_tool_ledger_designate(jsonb), public.tfai_tool_skill_activate(jsonb),
  public.tfai_tool_workpaper_template_activate(jsonb), public.tfai_tool_checklist_ontario(jsonb),
  public.tfai_tool_settings_change_list(jsonb), public.tfai_tool_worklist(jsonb);
ALTER FUNCTION public.tfai_r0_worklist(jsonb) RENAME TO tfai_tool_worklist;
ALTER FUNCTION public.tfai_r0_profile_set(jsonb) RENAME TO tfai_tool_profile_set;
ALTER FUNCTION public.tfai_r0_profile_get(jsonb) RENAME TO tfai_tool_profile_get;
ALTER FUNCTION public.tfai_r0_account_register(jsonb) RENAME TO tfai_tool_account_register;
ALTER FUNCTION public.tfai_r0_ledger_designate(jsonb) RENAME TO tfai_tool_ledger_designate;
ALTER FUNCTION public.tfai_r0_skill_activate(jsonb) RENAME TO tfai_tool_skill_activate;
ALTER FUNCTION public.tfai_r0_workpaper_template_activate(jsonb) RENAME TO tfai_tool_workpaper_template_activate;
ALTER FUNCTION public.tfai_r0_checklist_ontario(jsonb) RENAME TO tfai_tool_checklist_ontario;
ALTER FUNCTION public.tfai_r0_settings_change_list(jsonb) RENAME TO tfai_tool_settings_change_list;
DO $do$
DECLARE
  f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'tfai\_settings\_%'
              AND p.proname NOT IN ('tfai_settings_change_guard', 'tfai_settings_request_json') LOOP
    EXECUTE format('DROP FUNCTION %s', f);
  END LOOP;
END
$do$;
-- the web channel's WP-00 tool list (pg_get_functiondef of the definition the forward migration replaces)
CREATE OR REPLACE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  SELECT ws.* INTO s FROM public.tfai_web_session ws
    JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
    JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
    JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
   WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'APP', p_tool, s.user_id, s.connection_id, 'web-app', p_binding, p_token_sha256)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', s.user_id::text,
                                                                   'connection_id', s.connection_id));
END
$function$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP POLICY tfai_account_app_update ON public.tfai_account;
REVOKE UPDATE (display_name, institution) ON public.tfai_account FROM tfai_app;
DROP TABLE public.tfai_settings_stale;
DROP TABLE public.tfai_company_key;
DROP TABLE public.tfai_settings_version;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 5;
UPDATE public.tfai_instance SET schema_head = 5;
