-- Step 3 of the next version (TFAI-DEC-NEXT-002): what was there before gets its holder and its administrator, then the guards of the tables, the policies and the tools.
-- Every company that exists is an own company without the mark (R-202): nothing is guessed from a name, and nothing of a company is changed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the rows are visible to the K3 role
-- the holder: the owner who has been there longest, who is the person who opened the company
INSERT INTO public.tfai_company_holder (company_id, user_id, valid_from, named_by_id, accepted_by_id)
SELECT c.id, coalesce((SELECT m.user_id FROM public.tfai_membership m WHERE m.company_id = c.id AND m.role = 'OWNER' AND m.status = 'ACTIVE' ORDER BY m.id LIMIT 1), c.created_by_id), c.created_at, NULL, NULL
  FROM public.tfai_company c WHERE c.workspace_state <> 'DELETED';
-- the administrator: the one account of an installation from before this version
INSERT INTO public.tfai_administrator (user_id, valid_from, given_by)
SELECT u.id, public.tfai_clock(), 'schema head 66' FROM public.auth_user u
 WHERE u.is_active AND u.username NOT LIKE 'client:%'
 ORDER BY EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.user_id = u.id AND m.role = 'OWNER' AND m.status = 'ACTIVE') DESC, u.id LIMIT 1;
DO $grant$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['tfai_edition_guard()', 'tfai_company_kind_guard()', 'tfai_company_first_holder()', 'tfai_holder_keep()', 'tfai_holder_present()', 'tfai_membership_kind_guard()',
                           'tfai_cpa_account_guard()', 'tfai_audit_acted_as()', 'tfai_book_no_change()'] LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO tfai_migrator', f);
  END LOOP;
END
$grant$;
RESET ROLE;

CREATE TRIGGER tfai_installation_guard BEFORE INSERT OR UPDATE OR DELETE ON public.tfai_installation FOR EACH ROW EXECUTE FUNCTION public.tfai_edition_guard();
CREATE TRIGGER tfai_company_kind_guard BEFORE INSERT OR UPDATE OF kind, test_mark ON public.tfai_company FOR EACH ROW EXECUTE FUNCTION public.tfai_company_kind_guard();
CREATE TRIGGER tfai_company_first_holder AFTER INSERT ON public.tfai_company FOR EACH ROW EXECUTE FUNCTION public.tfai_company_first_holder();
CREATE TRIGGER tfai_company_holder_keep BEFORE UPDATE ON public.tfai_company_holder FOR EACH ROW EXECUTE FUNCTION public.tfai_holder_keep();
CREATE CONSTRAINT TRIGGER tfai_company_holder_present AFTER UPDATE ON public.tfai_company_holder DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_holder_present();
CREATE TRIGGER tfai_membership_kind_guard BEFORE INSERT OR UPDATE ON public.tfai_membership FOR EACH ROW EXECUTE FUNCTION public.tfai_membership_kind_guard();
CREATE TRIGGER tfai_cpa_account_guard BEFORE INSERT ON public.tfai_cpa_account FOR EACH ROW EXECUTE FUNCTION public.tfai_cpa_account_guard();
CREATE TRIGGER tfai_audit_acted_as BEFORE INSERT ON public.tfai_audit_event FOR EACH ROW EXECUTE FUNCTION public.tfai_audit_acted_as();
DO $trg$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_company_holder', 'tfai_holder_offer', 'tfai_platform_access', 'tfai_platform_view'] LOOP  -- only the deletion of the company clears these rows
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_book_no_change()', t || '_no_delete', t);
  END LOOP;
END
$trg$;
SET LOCAL ROLE tfai_svc;
DO $grant$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['tfai_edition_guard()', 'tfai_company_kind_guard()', 'tfai_company_first_holder()', 'tfai_holder_keep()', 'tfai_holder_present()', 'tfai_membership_kind_guard()',
                           'tfai_cpa_account_guard()', 'tfai_audit_acted_as()', 'tfai_book_no_change()'] LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%s FROM tfai_migrator', f);
  END LOOP;
END
$grant$;
RESET ROLE;

-- where a policy asked for the owner of a company, a CPA of the company counts too (R-010, R-011); what is beyond a role is asked by the tool
DO $policy$
DECLARE
  r record;
  v_old CONSTANT text := '= ''OWNER''::text';
  v_new CONSTANT text := '= ANY (ARRAY[''OWNER''::text, ''CPA''::text])';
BEGIN
  FOR r IN SELECT p.polname, c.relname, pg_get_expr(p.polqual, p.polrelid) AS q, pg_get_expr(p.polwithcheck, p.polrelid) AS w
             FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid WHERE c.relnamespace = 'public'::regnamespace ORDER BY c.relname, p.polname LOOP
    IF position('tfai_ctx_role' IN coalesce(r.q, '') || coalesce(r.w, '')) = 0 OR position(v_old IN coalesce(r.q, '') || coalesce(r.w, '')) = 0 THEN CONTINUE; END IF;
    EXECUTE format('ALTER POLICY %I ON public.%I%s%s', r.polname, r.relname, ' USING (' || replace(r.q, v_old, v_new) || ')', ' WITH CHECK (' || replace(r.w, v_old, v_new) || ')');
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
              WHERE c.relnamespace = 'public'::regnamespace AND (coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '')) ~ 'tfai_ctx_role[^=]*= ''OWNER''') THEN
    RAISE EXCEPTION 'E-RIGHTS-POLICY: a policy still asks for the owner alone';
  END IF;
END
$policy$;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('cpa_add', 'tfai_tool_cpa_add', true, 'DENY_CPA_ADD', NULL, NULL, false, 'MANAGE_MEMBERSHIP', false, false, '{gmail,name}', '{}', 'NO', 'HOLDER',
        'Add a CPA to an own company, in the web app only: gmail (the Google address) and name. The CPA works in this company at once, opens no company with it and never becomes its holder by it.'),
       ('person_list', 'tfai_tool_person_list', true, 'DENY_PERSON_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}', '{}', 'NO', 'ANY',
        'Who has access to the company and who had it, as owner, CPA or client, the days and who added or ended it, and who held the company when.'),
       ('person_end', 'tfai_tool_person_end', true, 'DENY_PERSON_END', NULL, NULL, false, 'MANAGE_MEMBERSHIP', false, false, '{member_id}', '{"member_id": {"type": "integer"}}', 'NO', 'ANY',
        'End the access of a person to the company, or leave it as an added CPA, in the web app only: member_id of person_list. The records of the company stay, with the name of the person. The holder cannot leave before another person took over.'),
       ('holder_offer', 'tfai_tool_holder_offer', true, 'DENY_HOLDER_OFFER', NULL, NULL, false, 'MANAGE_MEMBERSHIP', false, false, '{gmail}', '{}', 'NO', 'HOLDER',
        'Name the person who takes over the company, in the web app only: gmail. Nothing changes before that person accepts.'),
       ('holder_accept', 'tfai_tool_holder_accept', false, 'DENY_HOLDER_ACCEPT', NULL, NULL, false, NULL, false, false, '{offer_id}', '{}', 'NO', 'ANY',
        'Take over a company that its holder offered to you, in the web app only: offer_id of holder_offer_list. The right of the former holder to reset, archive or erase the company ends at once.'),
       ('holder_offer_end', 'tfai_tool_holder_offer_end', false, 'DENY_HOLDER_OFFER_END', NULL, NULL, false, NULL, false, false, '{offer_id}', '{}', 'NO', 'ANY',
        'Withdraw an offer to hand over a company, or decline one, in the web app only: offer_id of holder_offer_list.'),
       ('holder_offer_list', 'tfai_tool_holder_offer_list', false, 'DENY_HOLDER_OFFER_LIST', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'The open offers to hand over a company, made by you or to you.'),
       ('cpa_admit', 'tfai_tool_cpa_admit', false, 'DENY_CPA_ADMIT', NULL, NULL, false, NULL, false, false, '{gmail,name,active}', '{"active": {"type": "boolean"}}', 'NO', 'ADMINISTRATOR',
        'Let a CPA open companies for users of their own on this platform, or end this right with active false; in the web app only. gmail and name of the CPA. Companies that are open stay open.'),
       ('cpa_list', 'tfai_tool_cpa_list', false, 'DENY_CPA_LIST', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ADMINISTRATOR',
        'For the administrator: the CPAs of this installation with their address, whether they may open companies, the number of companies and whether the account is suspended.'),
       ('account_suspend', 'tfai_tool_account_suspend', false, 'DENY_ACCOUNT_SUSPEND', NULL, NULL, false, NULL, false, false, '{user_id,suspended,reason}', '{"user_id": {"type": "integer"}, "suspended": {"type": "boolean"}}', 'NO', 'ADMINISTRATOR',
        'Suspend the account of a CPA or open it again, with the reason, in the web app only: user_id of cpa_list. A suspended account reads and exports, nothing else.'),
       ('company_mark_set', 'tfai_tool_company_mark_set', true, 'DENY_COMPANY_MARK_SET', NULL, NULL, false, 'MANAGE_SETTINGS', false, false, '{marked}', '{"marked": {"type": "boolean"}}', 'NO', 'ADMINISTRATOR',
        'Mark an own company of the platform as the one for development and tests, or take the mark off, in the web app only. The mark changes no right; only the administrator sees it.'),
       ('platform_access_set', 'tfai_tool_platform_access_set', true, 'DENY_PLATFORM_ACCESS_SET', NULL, NULL, false, 'MANAGE_MEMBERSHIP', false, false, '{hours,reason}', '{"hours": {"type": "integer"}}', 'NO', 'HOLDER',
        'Let the administrator of the platform read one of your companies for a limited time, in the web app only: hours 1, 24 or 168, and the reason. Read, never change; every page the administrator opens is listed for you.'),
       ('platform_access_end', 'tfai_tool_platform_access_end', true, 'DENY_PLATFORM_ACCESS_END', NULL, NULL, false, 'MANAGE_MEMBERSHIP', false, false, '{access_id}', '{}', 'NO', 'HOLDER',
        'End such a permission before its time, in the web app only: access_id of platform_access_list.'),
       ('platform_access_list', 'tfai_tool_platform_access_list', false, 'DENY_PLATFORM_ACCESS_LIST', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'For a CPA: the permissions given to the administrator, with every page that was read. For the administrator: the permissions that are open now.');

-- beyond the role: the holder of the company, and the CPA once an own company has one
UPDATE public.tfai_tool SET allowed_to = 'HOLDER' WHERE name = ANY ('{client_set,agent_bind,agent_unbind,drive_root_request,company_setup_request,company_offboard,company_release}');
UPDATE public.tfai_tool SET allowed_to = 'CPA_FIRST' WHERE name = ANY ('{inbox_decide,extraction_confirm,figure_attest,reconciliation_run,reconciliation_rules_set,match_resolve,ledger_mark,cpa_package,cpa_adjustment_record,adjustment_place_set,coa_gifi_set,workpaper_create,workpaper_line_add,workpaper_conclude,year_review_set,year_status_transition,office_area_decide}');
UPDATE public.tfai_tool SET while_suspended = true WHERE name = ANY ('{full_export,export_open,output_request,task_get}');
-- a tool takes the parameters it names and no other: a call with another one is refused and told which (R-026)
UPDATE public.tfai_tool t SET params = CASE WHEN t.name = 'company_create' THEN '{legal_name,code}' ELSE ARRAY(SELECT k FROM jsonb_object_keys(t.types) k ORDER BY k) END WHERE t.params IS NULL;
UPDATE public.tfai_tool SET description = 'Open a company: the administrator one of the owner, a CPA one for a client of that CPA. Whoever opens it is its holder. code: a short code of the company, a capital letter and up to 11 capital letters, digits or hyphens.' WHERE name = 'company_create';
ALTER TABLE public.tfai_tool ALTER COLUMN params SET NOT NULL;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 66;
UPDATE public.tfai_instance SET schema_head = 66;
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF;
END
$cls$;
