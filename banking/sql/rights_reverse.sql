-- Reverse of rights_base.sql, rights_people.sql, rights_out.sql and rights_move.sql. What this version recorded about people and rights is history: with one row of it the migration is not
-- reversed. The holder that every company got, the administrator and an edition that was never used otherwise come again with the migration.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_cpa_account) OR EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.kind = 'CPA' OR c.test_mark) OR EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.role = 'CPA')
     OR EXISTS (SELECT 1 FROM public.tfai_company_holder h WHERE h.valid_until IS NOT NULL) OR EXISTS (SELECT 1 FROM public.tfai_holder_offer) OR EXISTS (SELECT 1 FROM public.tfai_account_suspension)
     OR EXISTS (SELECT 1 FROM public.tfai_platform_access) OR EXISTS (SELECT 1 FROM public.tfai_administrator a WHERE a.valid_until IS NOT NULL) OR EXISTS (SELECT 1 FROM public.tfai_installation) THEN
    RAISE EXCEPTION 'E-RIGHTS-HISTORY: an edition, a CPA, a change of the holder, a suspension, a permission or a mark is recorded; the migration of the rights is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = ANY ('{cpa_add,person_list,person_end,holder_offer,holder_accept,holder_offer_end,holder_offer_list,cpa_admit,cpa_list,account_suspend,company_mark_set,platform_access_set,platform_access_end,platform_access_list}');
ALTER TABLE public.tfai_tool ALTER COLUMN params DROP NOT NULL;
UPDATE public.tfai_tool SET params = NULL WHERE name = ANY ('{account_list,account_register,checklist_ontario,company_create,company_list,company_offboard,company_release,custody_record,custody_status,delivery_attest,delivery_get,delivery_list,delivery_prepare,draft_preview,event_candidates,event_confirm,exception_list,exception_raise,exception_resolve,export_open,export_status,full_export,history,ledger_designate,manual_record_create,mapping_create,match_create,match_resolve,posting_attest,posting_instructions,profile_get,profile_set,proposal_create,proposal_decide,proposal_get,proposal_history,proposal_list,proposal_not_actionable,proposal_reconcile,proposal_revise,proposal_submit,proposal_validate,proposal_withdraw,quarantine_status,readback_evaluate,readback_list,release_disposition_record,settings_change_list,skill_activate,skill_delta,skill_draft,skill_list,skill_template_list,snapshot_get,snapshot_import,source_batch_open,source_candidate,source_get,source_list,source_transition,statement_coverage,statement_get,statement_import,task_create,task_get,task_list,task_run_result,task_run_result_manual,task_run_start,task_switch_provider,transaction_list,transfer_pair,workpaper_conclude,workpaper_create,workpaper_export,workpaper_get,workpaper_line_add,workpaper_list,workpaper_template_activate,workpaper_template_list}');
UPDATE public.tfai_tool SET description = 'Create an own company (COMPANY_CREATE entitlement); the caller becomes its Owner.' WHERE name = 'company_create';

DO $policy$
DECLARE
  r record;
  v_old CONSTANT text := '= ANY (ARRAY[''OWNER''::text, ''CPA''::text])';
  v_new CONSTANT text := '= ''OWNER''::text';
BEGIN
  FOR r IN SELECT p.polname, c.relname, pg_get_expr(p.polqual, p.polrelid) AS q, pg_get_expr(p.polwithcheck, p.polrelid) AS w
             FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid WHERE c.relnamespace = 'public'::regnamespace ORDER BY c.relname, p.polname LOOP
    IF position('tfai_ctx_role' IN coalesce(r.q, '') || coalesce(r.w, '')) = 0 OR position(v_old IN coalesce(r.q, '') || coalesce(r.w, '')) = 0 THEN CONTINUE; END IF;
    EXECUTE format('ALTER POLICY %I ON public.%I%s%s', r.polname, r.relname, ' USING (' || replace(r.q, v_old, v_new) || ')', ' WITH CHECK (' || replace(r.w, v_old, v_new) || ')');
  END LOOP;
END
$policy$;
-- the server writes a list of values another way when its own text is read again; the text of b08_exceptions.sql gives the policy as it was
ALTER POLICY exception_app_update ON public.tfai_exception
  USING (company_id = (SELECT public.tfai_ctx_company_id()))
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND (risk NOT IN ('HIGH', 'CRITICAL') OR (SELECT public.tfai_ctx_role()) = 'OWNER')
    AND (resolved_by_id IS NULL OR resolved_by_id = (SELECT public.tfai_ctx_user_id()))
  );
DROP TRIGGER tfai_company_kind_guard ON public.tfai_company;
DROP TRIGGER tfai_company_first_holder ON public.tfai_company;
DROP TRIGGER tfai_membership_kind_guard ON public.tfai_membership;
DROP TRIGGER tfai_audit_acted_as ON public.tfai_audit_event;

GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['tfai_bk.reset_execute(uuid)',
$a$    RAISE EXCEPTION 'E-RESET-STATE' USING ERRCODE = 'TFA01';
  END IF;
  v_state := public.tfai_holder_refusal(r.subject_company, r.user_id);  -- the last question before anything is cleared: still the holder, still with access, not suspended
  IF v_state IS NOT NULL THEN
    RAISE EXCEPTION '%', v_state USING ERRCODE = 'TFA01';
  END IF;
  IF r.action = 'ARCHIVE' THEN$a$,
$a$    RAISE EXCEPTION 'E-RESET-STATE' USING ERRCODE = 'TFA01';
  END IF;
  IF r.action = 'ARCHIVE' THEN$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_holder_refusal(uuid, bigint) FROM tfai_bk_owner;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_year_lock_set_do(uuid, bigint, jsonb)',
$a$act"}'); END IF;
  IF v_act = 'LOCK' AND public.tfai_cpa_does(p_company, p_user) THEN RAISE EXCEPTION 'E-CPA-DOES' USING ERRCODE = 'TFA01'; END IF;
  IF v_act = 'UNLOCK' THEN  -- whoever closed the year, the owner, or the present holder of the company
    SELECT l.acted_by_id INTO v_by FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.year_end = per.end_date AND l.act = 'LOCK' ORDER BY l.id DESC LIMIT 1;
    IF v_by IS DISTINCT FROM p_user AND public.tfai_holder(p_company) IS DISTINCT FROM p_user::integer
       AND NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = p_company AND m.user_id = p_user AND m.status = 'ACTIVE' AND m.role = 'OWNER') THEN
      RAISE EXCEPTION 'E-LOCK-OTHER' USING ERRCODE = 'TFA01';
    END IF;
  END IF;$a$,
$a$act"}'); END IF;$a$],
    ['public.tfai_year_lock_set_do(uuid, bigint, jsonb)',
$a$v_note text;
  v_by bigint;
BEGIN$a$,
$a$v_note text;
BEGIN$a$],
    ['public.tfai_work_worklist(uuid)',
$a$NULL);
  IF public.tfai_is_client(public.tfai_ctx_user_id()) THEN RETURN '{}'::jsonb; END IF;  -- the texts of the AI tasks are not for a client
  RETURN$a$,
$a$NULL);
  RETURN$a$],
    ['public.tfai_web_session_open(jsonb, text, text, text, text)',
$a$p_email);
    IF v_code IS NULL THEN v_code := public.tfai_cpa_link(p_subject_sha256, p_email); END IF;
    $a$,
$a$p_email);
    $a$],
    ['public.tfai_user_decision_claim(uuid, bigint, jsonb)',
$a$decision_id"}'; END IF;
  v_code := public.tfai_tool_right((SELECT t.allowed_to FROM public.tfai_tool t WHERE t.name = d.tool), p_company, p_user);  -- the right of the person who confirms, now
  IF v_code IS NOT NULL THEN RAISE EXCEPTION '%', v_code USING ERRCODE = 'TFA01'; END$a$,
$a$decision_id"}'; END$a$],
    ['public.tfai_user_decision_claim(uuid, bigint, jsonb)',
$a$tfai_user_decision;
  v_code text;
BEGIN$a$,
$a$tfai_user_decision;
BEGIN$a$],
    ['public.tfai_tool_reset_preview(jsonb)',
$a$tfai_reset_channel(true);
 $a$,
$a$tfai_reset_channel(false);
 $a$],
    ['public.tfai_tool_proposal_withdraw(jsonb)',
$a$ NOT IN ('OWNER', 'CPA') $a$,
$a$ <> 'OWNER' $a$],
    ['public.tfai_tool_company_offboard(jsonb)',
$a$<> v_lead) THEN$a$,
$a$<> 'OWNER') THEN$a$],
    ['public.tfai_tool_company_offboard(jsonb)',
$a$<> v_lead ORDER$a$,
$a$<> 'OWNER' ORDER$a$],
    ['public.tfai_tool_company_offboard(jsonb)',
$a$v_id uuid;
  v_lead text := (SELECT CASE c.kind WHEN 'CPA' THEN 'CPA' ELSE 'OWNER' END FROM public.tfai_company c WHERE c.id = public.tfai_ctx_company_id());
BEGIN$a$,
$a$v_id uuid;
BEGIN$a$],
    ['public.tfai_tool_company_list(jsonb)',
$a$|| coalesce((SELECT public.tfai_company_facts(public.tfai_ctx_user_id())) -> 'companies' -> c.id::text, '{}'::jsonb)
           ORDER BY c.legal_name, c.id), '[]'))
         || ((SELECT public.tfai_company_facts(public.tfai_ctx_user_id())) -> 'account')  -- what this account may do in this installation$a$,
$a$ORDER BY c.legal_name, c.id), '[]'))$a$],
    ['public.tfai_tool_company_create(jsonb)',
$a$public.tfai_company_opened(v_cid, p ->> 'code$a$,
$a$jsonb_build_object('company_id', v_cid, 'role', 'OWNER', 'workspace_state', 'ACTIVE$a$],
    ['public.tfai_rollback_actor(uuid, text)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_reset_preview_make(uuid)',
$a$
BEGIN
  PERFORM public.tfai_lock_company_for_membership();
  v_no := public.tfai_reset_refused('reset_request:' || p_request);
  IF v_no IS NOT NULL THEN RETURN v_no; END IF;
  PERFORM$a$,
$a$
BEGIN
  PERFORM$a$],
    ['public.tfai_reset_preview_make(uuid)',
$a$tfai_reset_request;
  v_no jsonb;
  v_now$a$,
$a$tfai_reset_request;
  v_now$a$],
    ['public.tfai_reset_open(text, text)',
$a$END IF;
  PERFORM$a$,
$a$END IF;
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM$a$],
    ['public.tfai_reset_open(text, text)',
$a$
  v_no jsonb;
BEGIN
  PERFORM public.tfai_lock_company_for_membership();
  v_no := public.tfai_reset_refused(NULL);  -- the present holder, and nobody else
  IF v_no IS NOT NULL THEN RETURN v_no; $a$,
$a$
BEGIN
  IF v_cid IS NULL THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  $a$],
    ['public.tfai_reset_effect(text, text)',
$a$tfai_client_share', 'tfai_company_holder', 'tfai_holder_offer', 'tfai_platform_access', 'tfai_platform_view') AND $a$,
$a$tfai_client_share') AND $a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$r.legal_name$a$,
$a$coalesce(CASE WHEN r.action = 'DELETE' THEN public.tfai_company_code(r.subject_company) END, r.legal_name)$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$the full legal name of the company, whatever the action$a$,
$a$a deletion is confirmed with the code of the company when it has one, everything else with its legal name$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$tfai_lock_company_for_membership();
  v_no := public.tfai_reset_refused('reset_request:' || v_id);
  IF v_no IS NOT NULL THEN RETURN v_no; END IF;
  PERFORM$a$,
$a$tfai_lock_company_for_membership();
  PERFORM$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$request_id');
  v_no jsonb;
BEGIN$a$,
$a$request_id');
BEGIN$a$],
    ['public.tfai_reset_cancel_do(uuid)',
$a$tfai_reset_request;
  v_no jsonb;
BEGIN
  PERFORM public.tfai_lock_company_for_membership();
  v_no := public.tfai_reset_refused('reset_request:' || p_request);
  IF v_no IS NOT NULL THEN RETURN v_no; END IF;
  $a$,
$a$tfai_reset_request;
BEGIN
  $a$],
    ['public.tfai_requirement_write_do(uuid, bigint, text, jsonb)',
$a$-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "requirement_no"}'; END IF;
    IF o.company_id IS NULL AND NOT public.tfai_requirement_applies(o, NULL) THEN RAISE EXCEPTION 'E-HOLDER-ONLY' USING$a$,
$a$-FOUND' USING$a$],
    ['public.tfai_requirement_write_do(uuid, bigint, text, jsonb)',
$a$public.tfai_requirement_applies(x,$a$,
$a$(x.company_id IS NULL OR x.company_id =$a$],
    ['public.tfai_requirement_write_do(uuid, bigint, text, jsonb)',
$a$' THEN
    IF public.tfai_for_all(p) AND public.tfai_holder(p_company) IS DISTINCT FROM p_user::integer THEN
      RAISE EXCEPTION 'E-HOLDER-ONLY' USING ERRCODE = 'TFA01', DETAIL = '{"field": "for_all_companies"}';  -- all companies are the ones this person holds
    END IF;
    r$a$,
$a$' THEN
    r$a$],
    ['public.tfai_requirement_list_do(uuid, bigint, jsonb)',
$a$public.tfai_requirement_applies(r,$a$,
$a$(r.company_id IS NULL OR r.company_id =$a$],
    ['public.tfai_require(text)',
$a$-- and the administrator only inside a page that reads, with the authorization of the CPA (tfai_ctx_role says ADMIN in no other call)
  IF NOT v_role = ANY (a.roles) AND v_role <> 'ADMIN'$a$,
$a$IF NOT v_role = ANY (a.roles)$a$],
    ['public.tfai_push_news(bigint)',
$a$role <> 'CLIENT')$a$,
$a$role = 'OWNER')$a$],
    ['public.tfai_push_news(bigint)',
$a$) WHERE mine.role <> 'CLIENT'
    UNION ALL
  $a$,
$a$) WHERE mine.role = 'OWNER'
    UNION ALL
  $a$],
    ['public.tfai_push_news(bigint)',
$a$' WHERE mine.role <> 'CLIENT'
    UNION ALL
  $a$,
$a$' WHERE mine.role = 'OWNER'
    UNION ALL
  $a$],
    ['public.tfai_push_news(bigint)',
$a$'OWNER', 'CPA', 'CLIENT$a$,
$a$'OWNER', 'CLIENT$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$ = public.tfai_lead_role(c.id) AND$a$,
$a$ = 'OWNER' AND$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$user_id = p_user_id AND m.role IN ('OWNER', 'CPA') AND m.status = 'ACTIVE';
    IF$a$,
$a$user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE';
    IF$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$client:%' AND u.username NOT LIKE 'cpa:%')
 $a$,
$a$client:%')
 $a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$p_active AND NOT public.tfai_is_cpa_account(p_user_id) AND (EXISTS$a$,
$a$p_active AND (EXISTS$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$user_id = p_user_id AND m.role IN ('OWNER', 'CPA') AND m.status = 'ACTIVE';
    PERFORM$a$,
$a$user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE';
    PERFORM$a$],
    ['public.tfai_op_drill_record(jsonb)',
$a$role IN ('OWNER', 'CPA') AND$a$,
$a$role = 'OWNER' AND$a$],
    ['public.tfai_op_drill_company(jsonb)',
$a$v_uid, CASE v_kind WHEN 'CPA' THEN 'CPA' ELSE 'OWNER' END, '$a$,
$a$v_uid, 'OWNER', '$a$],
    ['public.tfai_op_drill_company(jsonb)',
$a$RECOVERY_DRILL', v_kind);
  INSERT$a$,
$a$RECOVERY_DRILL');
  INSERT$a$],
    ['public.tfai_op_drill_company(jsonb)',
$a$purpose, kind)
  VALUES$a$,
$a$purpose)
  VALUES$a$],
    ['public.tfai_op_drill_company(jsonb)',
$a$tfai_deployment;
  v_kind text := CASE public.tfai_edition() WHEN 'CPA' THEN 'CPA' ELSE 'OWN' END;
BEGIN$a$,
$a$tfai_deployment;
BEGIN$a$],
    ['public.tfai_op_drill_candidate(jsonb)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_op_backup_attest(jsonb)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_not_actionable(uuid)',
$a$role IN ('OWNER', 'CPA')) $a$,
$a$role = 'OWNER') $a$],
    ['public.tfai_log_write_do(uuid, bigint, text, jsonb)',
$a$';
    END IF;
    IF public.tfai_for_all(p) AND NOT public.tfai_is_administrator(p_user) THEN RAISE EXCEPTION 'E-ADMIN-ONLY' USING ERRCODE = 'TFA01', DETAIL = '{"field": "for_all_companies"}'; END IF;$a$,
$a$';
    END IF;$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$| '.'),
      ('CPA_ADDED', 'EVENT', true, 'A CPA was added to this company: ' || coalesce(d ->> 'name', '') || '.'),
      ('PERSON_ENDED', 'EVENT', true, CASE WHEN d ->> 'left' = 'true' THEN coalesce(d ->> 'name', '') || ' left this company.' ELSE 'The access of ' || coalesce(d ->> 'name', '') || ' to this company was ended.' END || ' Nothing was deleted.'),
      ('HOLDER_NAMED', 'EVENT', true, coalesce(d ->> 'name', '') || ' was named to take over this company and has not accepted yet.'),
      ('HOLDER_CHANGED', 'EVENT', true, 'This company was handed over from ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
      ('HOLDER_OFFER_ENDED', 'EVENT', false, 'The company is not handed over: the offer was ' || CASE d ->> 'state' WHEN 'DECLINED' THEN 'declined' ELSE 'withdrawn' END || '.'),
      ('CPA_ADMITTED', 'EVENT', false, coalesce(d ->> 'name', '') || ' may open companies for users of their own.'),
      ('CPA_ADMISSION_ENDED', 'EVENT', false, coalesce(d ->> 'name', '') || ' may no longer open companies; the companies that are open stay.'),
      ('CPA_LINKED', 'EVENT', false, 'A CPA signed in with their Google account for the first time.'),
      ('ACCOUNT_SUSPENDED', 'EVENT', false, 'The account of ' || coalesce(d ->> 'name', '') || ' was suspended: ' || coalesce(d ->> 'reason', '')),
      ('ACCOUNT_REOPENED', 'EVENT', false, 'The account of ' || coalesce(d ->> 'name', '') || ' is open again: ' || coalesce(d ->> 'reason', '')),
      ('COMPANY_MARK_SET', 'EVENT', false, 'The mark for the company of development and tests was ' || CASE WHEN d ->> 'marked' = 'true' THEN 'set' ELSE 'taken off' END || ': ' || coalesce(d ->> 'name', '') || '.'),
      ('PLATFORM_ACCESS_GIVEN', 'EVENT', true, 'The administrator may read this company for ' || CASE d ->> 'hours' WHEN '1' THEN 'one hour' WHEN '24' THEN 'one day' ELSE 'seven days' END || ': ' || coalesce(d ->> 'reason', '')),
      ('PLATFORM_ACCESS_ENDED', 'EVENT', true, 'The administrator may no longer read this company.'),
      ('EDITION_SET', 'EVENT', false, 'The kind of this installation was set to ' || coalesce(d ->> 'to', '') || ' on the command line.'),
      ('ADMINISTRATOR_SET', 'EVENT', false, 'The right to administer this installation was given on the command line.'),
      ('DENY_RESET', 'EVENT', false, 'A reset, an archive or a deletion of ' || CASE WHEN d ->> 'code' IN ('E-HOLDER-ONLY', 'E-ACCOUNT-SUSPENDED') THEN 'this company' ELSE 'a company' END || ' was refused: ' || CASE d ->> 'code' WHEN 'E-HOLDER-ONLY' THEN 'only its present holder may do it' WHEN 'E-ACCOUNT-SUSPENDED' THEN 'the account is suspended'
        ELSE 'the person has no access to it' END || '.')
    )$a$,
$a$| '.')
    )$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$AND public.tfai_log_shared(x, p_company, p_user, v_admin, v_holds))) AND NOT (v_client AND x.code ~ '^(WORK_TASK|SKILL)_') $a$,
$a$AND NOT public.tfai_is_client(p_user))) $a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$AND public.tfai_log_shared(x, p_company, p_user, v_admin, v_holds))) AND NOT (v_client AND x.code ~ '^(WORK_TASK|SKILL)_')
$a$,
$a$AND NOT public.tfai_is_client(p_user)))
$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$jsonb;
  v_admin boolean := public.tfai_is_administrator(p_user);  -- entries of the whole installation
  v_holds boolean := public.tfai_holder(p_company) IS NOT DISTINCT FROM p_user::integer;
  v_client boolean := public.tfai_is_client(p_user);        -- a client sees nothing of the work of the AI
BEGIN$a$,
$a$jsonb;
BEGIN$a$],
    ['public.tfai_log_json(tfai_event_log)',
$a$origin, 'acted_as', e.acted_as, 'event_at$a$,
$a$origin, 'event_at$a$],
    ['public.tfai_log_entry(uuid, jsonb)',
$a$= p_company OR (x.company_id IS NULL AND public.tfai_log_shared(x, p_company, public.tfai_ctx_user_id(),
      public.tfai_is_administrator(public.tfai_ctx_user_id()), public.tfai_holder(p_company) IS NOT DISTINCT FROM public.tfai_ctx_user_id()::integer))$a$,
$a$IS NULL OR x.company_id = p_company$a$],
    ['public.tfai_intake_owner(uuid)',
$a$IN ('OWNER', 'CPA')
   ORDER BY m.user_id IS NOT DISTINCT FROM public.tfai_holder(p_company) DESC,$a$,
$a$= 'OWNER'
   ORDER BY$a$],
    ['public.tfai_instructions_version(uuid)',
$a$public.tfai_requirement_applies(r, p_company)$a$,
$a$r.company_id IS NULL OR r.company_id = p_company$a$],
    ['public.tfai_instructions_json(uuid, bigint)',
$a$public.tfai_requirement_applies(x,$a$,
$a$(x.company_id IS NULL OR x.company_id =$a$],
    ['public.tfai_instructions_guard()',
$a$tfai_company c JOIN public.tfai_membership m ON m.company_id = c.id AND m.user_id = NEW.recorded_by_id AND m.status = 'ACTIVE' WHERE $a$,
$a$tfai_company c WHERE $a$],
    ['public.tfai_instance_owner(text)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_export_actor(uuid, text)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$ORDER BY m.role DESC, m.user_id$a$,
$a$ORDER BY m.user_id$a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$role IN ('OWNER', 'CPA')
 $a$,
$a$role = 'OWNER'
 $a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$IS NULL AND public.tfai_desk_covers(r.company_id, r.recorded_by_id))
    $a$,
$a$IS NULL)
    $a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$IS NULL AND public.tfai_desk_covers(e.company_id, e.recorded_by_id)) OR EXISTS$a$,
$a$IS NULL) OR EXISTS$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$infinity') AND public.tfai_desk_covers(r.company_id, r.recorded_by_id))
    $a$,
$a$infinity'))
    $a$],
    ['public.tfai_desk_notes()',
$a$written_at IS NULL AND public.tfai_desk_covers(e.company_id, e.recorded_by_id)
$a$,
$a$written_at IS NULL
$a$],
    ['public.tfai_desk_notes()',
$a$IS NULL AND public.tfai_desk_covers(r.company_id, r.recorded_by_id)
  UNION$a$,
$a$IS NULL
  UNION$a$],
    ['public.tfai_ctx_role()',
$a$ = 'ACTIVE'), CASE WHEN public.tfai_ctx_company_id() IS NOT NULL THEN 'ADMIN' END)
$a$,
$a$ = 'ACTIVE'
$a$],
    ['public.tfai_ctx_role()',
$a$
  SELECT coalesce((SELECT m.$a$,
$a$
  SELECT m.$a$],
    ['public.tfai_ctx_company_id()',
$a$IF;
  IF public.tfai_platform_reads(v_cid, v_uid) THEN
    RETURN v_cid;  -- the administrator, in a page that only reads, while the CPA allows it
  END IF;
  RETURN$a$,
$a$IF;
  RETURN$a$],
    ['public.tfai_create_company(text)',
$a$v_uid, CASE v_kind WHEN 'CPA' THEN 'CPA' ELSE 'OWNER' END, '$a$,
$a$v_uid, 'OWNER', '$a$],
    ['public.tfai_create_company(text)',
$a$ v_uid, v_kind);
  INSERT$a$,
$a$ v_uid);
  INSERT$a$],
    ['public.tfai_create_company(text)',
$a$created_by_id, kind)
  VALUES$a$,
$a$created_by_id)
  VALUES$a$],
    ['public.tfai_create_company(text)',
$a$v_kind := public.tfai_may_open(v_uid);  -- the edition and the account decide the kind of company; there is no limit on the number
  IF v_kind IS NULL$a$,
$a$IF NOT EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = v_uid AND e.kind = 'COMPANY_CREATE')$a$],
    ['public.tfai_create_company(text)',
$a$gen_random_uuid();
  v_kind text;
BEGIN$a$,
$a$gen_random_uuid();
BEGIN$a$],
    ['public.tfai_company_lacks_active_owner(uuid)',
$a$ = public.tfai_lead_role(p_company_id) AND$a$,
$a$ = 'OWNER' AND$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$address of an owner or of a CPA$a$,
$a$CPA's own address$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$email))
                                             UNION ALL SELECT 1 FROM public.tfai_cpa_account a WHERE a.gmail_key = n.gmail_key) THEN$a$,
$a$email))) THEN$a$],
    ['public.tfai_client_list_do(bigint)',
$a$ = public.tfai_lead_role(c.id) WHERE$a$,
$a$ = 'OWNER' WHERE$a$],
    ['public.tfai_check_owner_account()',
$a$user_id = OLD.id AND m.role IN ('OWNER', 'CPA') AND m.status = 'ACTIVE'
$a$,
$a$user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
$a$],
    ['public.tfai_check_owner_account()',
$a$user_id = OLD.id AND m.role IN ('OWNER', 'CPA') AND m.status = 'ACTIVE')$a$,
$a$user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE')$a$],
    ['public.tfai_change_membership(uuid, bigint, text, text)',
$a$ = v_target.role AND$a$,
$a$ = 'OWNER' AND$a$],
    ['public.tfai_change_membership(uuid, bigint, text, text)',
$a$<> v_target.role) THEN$a$,
$a$<> 'OWNER') THEN$a$],
    ['public.tfai_change_membership(uuid, bigint, text, text)',
$a$role = public.tfai_lead_role(p_company_id) AND ($a$,
$a$role = 'OWNER' AND ($a$],
    ['public.tfai_change_membership(uuid, bigint, text, text)',
$a$FROM public.tfai_lead_role(p_company_id) THEN$a$,
$a$FROM 'OWNER' THEN$a$],
    ['public.tfai_cascade_membership()',
$a$ NOT IN ('OWNER', 'CPA'))$a$,
$a$ <> 'OWNER')$a$],
    ['public.tfai_cascade_membership()',
$a$role IN ('OWNER', 'CPA') AND$a$,
$a$role = 'OWNER' AND$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$fiscal_period_list',
                                  'cpa_add', 'person_list', 'person_end', 'holder_offer', 'holder_accept', 'holder_offer_end', 'holder_offer_list', 'cpa_admit', 'cpa_list',
                                  'account_suspend', 'company_mark_set', 'platform_access_set', 'platform_access_end', 'platform_access_list') THEN$a$,
$a$fiscal_period_list') THEN$a$],
    ['public.tfai_backup_status_json()',
$a$public.tfai_is_administrator(v_uid);  -- the backups are those of the whole installation
  RETURN jsonb_build_object(
    'sets_shown', v_owner,$a$,
$a$EXISTS (SELECT 1 FROM public.tfai_membership m
                      WHERE m.user_id = v_uid AND m.status = 'ACTIVE' AND m.role = 'OWNER');
  RETURN jsonb_build_object($a$],
    ['public.tfai_audit_to_log()',
$a$NULL);
  IF NEW.acted_as IS NOT NULL THEN UPDATE public.tfai_event_log SET acted_as = NEW.acted_as WHERE id = v_entry AND acted_as IS DISTINCT FROM NEW.acted_as; END IF;
  RETURN$a$,
$a$NULL);
  RETURN$a$],
    ['public.tfai_audit_to_log()',
$a$, '') WHEN NEW.action = 'DENY_RESET' AND NEW.company_id IS NULL THEN ''  -- a company that the person does not have: the audit row holds what was named
         ELSE NEW$a$,
$a$, '') ELSE NEW$a$],
    ['public.tfai_audit_to_log()',
$a$
    -- the reset log has the details; on the platform the general log says nothing about a company of a CPA
    IF public.tfai_edition() <> 'CPA' AND EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = v_company AND c.kind = 'CPA') THEN RETURN NULL; END IF;
    v_company := NULL;
  END IF;
  v_entry :=$a$,
$a$ v_company := NULL; END IF;
  PERFORM$a$],
    ['public.tfai_audit_to_log()',
$a$v_more text;
  v_entry bigint;
BEGIN$a$,
$a$v_more text;
BEGIN$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$v_code) || v_extra;
      END IF;
    END IF;
  END IF;
  -- beyond the role: what only the holder, the CPA or the administrator may do; a suspended account reads and exports
  v_code := public.tfai_tool_right(t.allowed_to, public.tfai_ctx_company_id(), v_uid);
  IF v_code IS NULL AND NOT t.read_only AND NOT t.while_suspended AND public.tfai_account_suspended(v_uid) THEN v_code := 'E-ACCOUNT-SUSPENDED'; END IF;
  IF v_code IS NOT NULL THEN
    v_subject := coalesce(t.subject_prefix, 'company') || ':' || left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64);
    PERFORM public.tfai_deny(t.deny_action, v_subject, v_code, jsonb_build_object('tool', p_tool));
    RETURN jsonb_build_object('ok', false, 'code', v_code)$a$,
$a$'E-NOT-FOUND');
    END IF$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$v_code, jsonb_build_object('tool', p_tool));
        IF v_state IS NULL THEN v_extra := public.tfai_own_companies(v_raw, v_uid); END IF;
        $a$,
$a$'E-NOT-FOUND',
                               jsonb_build_object('tool', p_tool));
      $a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$company, with the companies this person has. The administrator reads a company of a CPA while the CPA allows it.
      v_state := public.tfai_platform_seen(v_raw, v_uid, p_tool);
      IF v_state IS DISTINCT FROM 'READ' THEN
        v_code := CASE v_state WHEN 'WRITE' THEN 'E-ACCESS-READ-ONLY' ELSE 'E-NOT-FOUND' END;
        PERFORM$a$,
$a$company
      PERFORM$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$NULL OR public.tfai_ctx_role() = 'ADMIN' THEN
      -- $a$,
$a$NULL THEN  -- $a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
RESET ROLE;
DROP POLICY entitlement_svc_insert ON public.tfai_entitlement;
DROP POLICY entitlement_svc_update ON public.tfai_entitlement;
REVOKE INSERT, UPDATE (valid_until) ON public.tfai_entitlement FROM tfai_svc;
REVOKE USAGE ON SEQUENCE public.tfai_entitlement_id_seq FROM tfai_svc;
DROP TABLE public.tfai_platform_view, public.tfai_platform_access, public.tfai_account_suspension, public.tfai_cpa_account, public.tfai_holder_offer, public.tfai_company_holder,
  public.tfai_administrator, public.tfai_installation;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_installation,tfai_administrator,tfai_company_holder,tfai_holder_offer,tfai_cpa_account,tfai_account_suspension,tfai_platform_access,tfai_platform_view}');
SET LOCAL ROLE tfai_svc;
DROP FUNCTION
  public.tfai_tool_platform_access_list(jsonb),
  public.tfai_tool_platform_access_end(jsonb),
  public.tfai_tool_platform_access_set(jsonb),
  public.tfai_tool_company_mark_set(jsonb),
  public.tfai_tool_account_suspend(jsonb),
  public.tfai_tool_cpa_list(jsonb),
  public.tfai_tool_cpa_admit(jsonb),
  public.tfai_tool_holder_offer_list(jsonb),
  public.tfai_tool_holder_offer_end(jsonb),
  public.tfai_tool_holder_accept(jsonb),
  public.tfai_tool_holder_offer(jsonb),
  public.tfai_tool_person_end(jsonb),
  public.tfai_tool_person_list(jsonb),
  public.tfai_tool_cpa_add(jsonb),
  public.tfai_reset_refused(text),
  public.tfai_company_opened(uuid, text),
  public.tfai_own_companies(text, bigint),
  public.tfai_access_ended(text, bigint),
  public.tfai_company_facts(bigint),
  public.tfai_platform_access_list_do(bigint),
  public.tfai_platform_access_end_do(uuid, bigint, jsonb),
  public.tfai_platform_access_set_do(uuid, bigint, jsonb),
  public.tfai_company_mark_set_do(uuid, bigint, jsonb),
  public.tfai_account_suspend_do(bigint, jsonb),
  public.tfai_cpa_list_do(bigint),
  public.tfai_cpa_admit_do(bigint, jsonb),
  public.tfai_holder_offer_list_do(bigint),
  public.tfai_holder_offer_end_do(bigint, jsonb),
  public.tfai_holder_accept_do(bigint, jsonb),
  public.tfai_holder_offer_do(uuid, bigint, jsonb),
  public.tfai_may_hold(text, bigint),
  public.tfai_person_end_do(uuid, bigint, jsonb),
  public.tfai_person_list_do(uuid, bigint),
  public.tfai_cpa_add_do(uuid, bigint, jsonb),
  public.tfai_cpa_json(integer),
  public.tfai_cpa_link(text, text),
  public.tfai_cpa_account_put(bigint, jsonb),
  public.tfai_int_field(jsonb, text, integer, integer),
  public.tfai_op_administrator_set(text, text),
  public.tfai_op_edition_set(text, text),
  public.tfai_op_installation_json(),
  public.tfai_audit_acted_as(),
  public.tfai_cpa_account_guard(),
  public.tfai_membership_kind_guard(),
  public.tfai_holder_present(),
  public.tfai_holder_keep(),
  public.tfai_company_first_holder(),
  public.tfai_company_kind_guard(),
  public.tfai_edition_guard(),
  public.tfai_desk_covers(uuid, bigint),
  public.tfai_log_shared(public.tfai_event_log, uuid, bigint, boolean, boolean),
  public.tfai_requirement_applies(public.tfai_requirement, uuid),
  public.tfai_acted_as(uuid, bigint),
  public.tfai_platform_seen(text, bigint, text),
  public.tfai_platform_reads(uuid, bigint),
  public.tfai_platform_open(uuid, bigint),
  public.tfai_administrator_only(bigint, boolean),
  public.tfai_holder_only(uuid, bigint),
  public.tfai_person_name(bigint),
  public.tfai_web_only(),
  public.tfai_tool_right(text, uuid, bigint),
  public.tfai_cpa_does(uuid, bigint),
  public.tfai_may_open(bigint),
  public.tfai_holder_refusal(uuid, bigint),
  public.tfai_holder(uuid),
  public.tfai_account_suspended(bigint),
  public.tfai_is_administrator(bigint),
  public.tfai_is_cpa_account(bigint),
  public.tfai_lead_role(uuid),
  public.tfai_edition_kinds(text),
  public.tfai_edition();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_authority DROP CONSTRAINT tfai_authority_roles_check;
UPDATE public.tfai_authority SET roles = '{OWNER}';
ALTER TABLE public.tfai_authority ADD CONSTRAINT tfai_authority_roles_check CHECK (roles = '{OWNER}'::text[]);
ALTER TABLE public.tfai_tool DROP COLUMN while_suspended;
ALTER TABLE public.tfai_tool DROP COLUMN allowed_to;
ALTER TABLE public.tfai_event_log DROP COLUMN acted_as;
ALTER TABLE public.tfai_audit_event DROP COLUMN acted_as;
ALTER TABLE public.tfai_company DROP CONSTRAINT tfai_company_test_mark;
ALTER TABLE public.tfai_company DROP COLUMN test_mark;
ALTER TABLE public.tfai_company DROP COLUMN kind;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 65;
UPDATE public.tfai_instance SET schema_head = 65;
