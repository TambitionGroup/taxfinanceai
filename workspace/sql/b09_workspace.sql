-- B-09 worklist and views as H-1 tools (FSD 0.3 UI.01–UI.06, UI.10, UI.13; FC-01.03–01.08, 01.14).
-- Architecture H-1 drops the Django views in production; the AI host renders these tool results.
-- Tenancy writes stay in the B-03 SECURITY DEFINER functions; these tools only call them.
-- Executed by tfai_migrator; functions owned by tfai_svc.

-- Tool catalogue: the authority action that gates each tool (NULL = any ACTIVE member may call it).
-- Backfilled from each existing tool function's first authority check; later tools declare it.
ALTER TABLE public.tfai_tool ADD COLUMN action text REFERENCES public.tfai_authority (action);
UPDATE public.tfai_tool t
   SET action = substring(p.prosrc FROM 'tfai_require\(''([A-Z_]+)''\)')
  FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace AND p.proname = t.fn;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- one-use invitation token: 256 bits from two strong random UUIDs' random hex; only its SHA-256 is stored
CREATE FUNCTION public.tfai_new_token() RETURNS text
LANGUAGE sql VOLATILE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8')), 'hex')
$fn$;

CREATE FUNCTION public.tfai_token_sha(p_token text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(btrim(coalesce(p_token, '')), 'UTF8')), 'hex')
$fn$;

-- ---------------------------------------------------------------- UI.01 companies
CREATE FUNCTION public.tfai_tool_company_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('companies', coalesce(jsonb_agg(jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name,
           'workspace_state', c.workspace_state, 'role', m.role) ORDER BY c.legal_name, c.id), '[]'))
    FROM public.tfai_company c JOIN public.tfai_membership m ON m.company_id = c.id
   WHERE m.user_id = public.tfai_ctx_user_id() AND m.status = 'ACTIVE'
$fn$;

CREATE FUNCTION public.tfai_tool_company_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_create_company(p->>'legal_name');
BEGIN
  RETURN jsonb_build_object('company_id', v_cid, 'role', 'OWNER', 'workspace_state', 'ACTIVE');
END
$fn$;

CREATE FUNCTION public.tfai_tool_company_create_client(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_token text := public.tfai_new_token();
  v_cid uuid;
BEGIN
  v_cid := public.tfai_create_client_company(p->>'legal_name', p->>'owner_email', public.tfai_token_sha(v_token), 168);
  -- the token is shown once to the CPA for out-of-band delivery to the intended Owner
  RETURN jsonb_build_object('company_id', v_cid, 'role', 'CPA', 'workspace_state', 'OWNER_PENDING', 'token', v_token,
                            'expires_in_hours', 168);
END
$fn$;

CREATE FUNCTION public.tfai_tool_invitation_accept(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF coalesce(p->>'token', '') !~ '^\s*[0-9A-Za-z_-]{20,128}\s*$' THEN
    RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('company_id', public.tfai_accept_invitation(public.tfai_token_sha(p->>'token')));
END
$fn$;

-- ---------------------------------------------------------------- UI.02 members and invitations
-- Production roles (Architecture H-1 §3): an Owner or a CPA; USER stays in the schema but is not offered.
CREATE FUNCTION public.tfai_tool_member_invite(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_token text := public.tfai_new_token();
BEGIN
  PERFORM public.tfai_require('MANAGE_MEMBERSHIP');
  IF coalesce(p->>'role', '') NOT IN ('OWNER', 'CPA') THEN RAISE EXCEPTION 'E-ROLE-INVALID' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_invite_member(public.tfai_ctx_company_id(), p->>'email', p->>'role', public.tfai_token_sha(v_token), 168);
  RETURN jsonb_build_object('token', v_token, 'role', p->>'role', 'expires_in_hours', 168);
END
$fn$;

CREATE FUNCTION public.tfai_tool_membership_change(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_MEMBERSHIP');
  IF coalesce(p->>'membership_id', '') !~ '^[0-9]{1,18}$' THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF p->>'action' = 'CHANGE_ROLE' AND coalesce(p->>'new_role', '') NOT IN ('OWNER', 'CPA') THEN
    RAISE EXCEPTION 'E-ROLE-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_change_membership(public.tfai_ctx_company_id(), (p->>'membership_id')::bigint, p->>'action',
                                        p->>'new_role');
  RETURN jsonb_build_object('membership_id', (p->>'membership_id')::bigint, 'action', p->>'action');
END
$fn$;

CREATE FUNCTION public.tfai_tool_member_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'members', (SELECT coalesce(jsonb_agg(jsonb_build_object('membership_id', m.id, 'user_id', m.user_id, 'email', u.email,
                  'role', m.role, 'status', m.status, 'created_at', m.created_at, 'revoked_at', m.revoked_at)
                  ORDER BY m.status, m.created_at, m.id), '[]')
                  FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id),
    -- visible to an Owner, or to the member who created the invitation (RLS)
    'invitations', (SELECT coalesce(jsonb_agg(jsonb_build_object('invitation_id', i.id, 'kind', i.kind,
                  'intended_email', i.intended_email, 'role', i.role, 'expires_at', i.expires_at,
                  'state', CASE WHEN i.consumed_at IS NOT NULL THEN 'ACCEPTED' WHEN i.expires_at <= now() THEN 'EXPIRED'
                                ELSE 'PENDING' END) ORDER BY i.created_at, i.id), '[]')
                  FROM public.tfai_invitation i))
$fn$;

-- ---------------------------------------------------------------- UI.13 company home / worklist
CREATE FUNCTION public.tfai_tool_worklist(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'company', (SELECT jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'workspace_state', c.workspace_state)
                  FROM public.tfai_company c WHERE c.id = public.tfai_ctx_company_id()),
    'role', public.tfai_ctx_role(),
    -- the tools this caller may use now (same rule as tfai_require: role and workspace state)
    'actions', (SELECT coalesce(jsonb_agg(t.name ORDER BY t.name), '[]') FROM public.tfai_tool t
                  LEFT JOIN public.tfai_authority a ON a.action = t.action
                 WHERE t.needs_company AND (t.action IS NULL OR (public.tfai_ctx_role() = ANY (a.roles)
                   AND (a.pending_allowed OR (SELECT workspace_state FROM public.tfai_company
                                               WHERE id = public.tfai_ctx_company_id()) = 'ACTIVE')))),
    'proposals_by_status', (SELECT jsonb_object_agg(s, coalesce(n, 0)) FROM unnest(ARRAY['PROPOSED', 'VALIDATED',
                  'PENDING_APPROVAL', 'APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED',
                  'RECONCILED', 'REJECTED', 'WITHDRAWN']) s
                  LEFT JOIN (SELECT status, count(*) n FROM public.tfai_proposal GROUP BY status) x ON x.status = s),
    'pending_approvals', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', id, 'kind', kind,
                  'version_no', current_version_no, 'created_at', created_at) ORDER BY created_at, id), '[]')
                  FROM public.tfai_proposal WHERE status = 'PENDING_APPROVAL'),
    'open_exceptions_by_risk', (SELECT jsonb_object_agg(r, coalesce(n, 0)) FROM unnest(ARRAY['INFO', 'LOW', 'MEDIUM',
                  'HIGH', 'CRITICAL']) r
                  LEFT JOIN (SELECT risk, count(*) n FROM public.tfai_exception WHERE status = 'OPEN' GROUP BY risk) x
                    ON x.risk = r),
    'unresolved', jsonb_build_object(
      'lines_without_event', (SELECT count(*) FROM public.tfai_txn_line
                               WHERE duplicate_of_id IS NULL AND economic_event_id IS NULL AND match_state = 'UNMATCHED'),
      'unresolved_matches', (SELECT count(*) FROM public.tfai_manual_match WHERE state = 'UNRESOLVED')),
    'snapshot', (SELECT jsonb_build_object('snapshot_id', s.id, 'as_of', s.as_of,
                  'age_seconds', greatest(0, floor(extract(epoch FROM now() - s.as_of)))::bigint,
                  'uploaded_by', s.uploaded_by, 'coverage_basis', s.coverage_basis, 'form', s.form)
                  FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
                    ON d.id = s.designation_id AND d.superseded_at IS NULL
                 ORDER BY s.as_of DESC, s.id LIMIT 1),
    -- balances only as stated by a statement, labelled with its as_of date; never a period lock
    'balances', (SELECT coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'display_name', a.display_name,
                  'currency', a.currency, 'closing_minor', st.closing_minor, 'as_of', st.period_end,
                  'statement_id', st.id, 'balance_state', st.balance_state, 'basis', 'STATEMENT') ORDER BY a.created_at), '[]')
                  FROM public.tfai_account a
                  JOIN LATERAL (SELECT * FROM public.tfai_statement s WHERE s.account_id = a.id
                                 ORDER BY s.period_end DESC, s.imported_at DESC LIMIT 1) st ON true),
    'deliveries', NULL)  -- invoice delivery states arrive with B-15
$fn$;

-- ---------------------------------------------------------------- UI.06 proposal detail history
CREATE FUNCTION public.tfai_tool_proposal_history(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'proposal_id');
BEGIN
  PERFORM 1 FROM public.tfai_proposal WHERE id = v_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_proposal_json(v_id) || jsonb_build_object(
    'versions', (SELECT jsonb_agg(jsonb_build_object('version_no', v.version_no, 'content', v.content,
                   'content_sha256', v.content_sha256, 'profile_version_no', v.profile_version_no,
                   'created_by', v.created_by, 'created_at', v.created_at) ORDER BY v.version_no)
                   FROM public.tfai_proposal_version v WHERE v.proposal_id = v_id),
    'confirmations', (SELECT coalesce(jsonb_agg(jsonb_build_object('confirmation_id', c.id, 'version_no', c.version_no,
                   'decision', c.decision, 'actor_id', c.actor_id, 'created_at', c.created_at,
                   'state', CASE WHEN c.decision = 'REJECT' THEN 'REJECTED' WHEN c.consumed_at IS NOT NULL THEN 'CONSUMED'
                                 WHEN c.superseded_at IS NOT NULL THEN 'SUPERSEDED' ELSE 'ACTIONABLE' END,
                   'superseded_reason', c.superseded_reason, 'superseded_at', c.superseded_at, 'consumed_at', c.consumed_at)
                   ORDER BY c.created_at, c.id), '[]')
                   FROM public.tfai_confirmation c WHERE c.proposal_id = v_id),
    'validity_events', (SELECT coalesce(jsonb_agg(jsonb_build_object('reason', e.reason, 'trigger_ref', e.trigger_ref,
                   'actor_kind', e.actor_kind, 'from_status', e.from_status, 'to_status', e.to_status, 'at', e.at)
                   ORDER BY e.at, e.id), '[]')
                   FROM public.tfai_validity_event e WHERE e.proposal_id = v_id),
    'attestations', (SELECT coalesce(jsonb_agg(jsonb_build_object('attestation_id', a.id, 'version_no', a.version_no,
                   'confirmation_id', a.confirmation_id, 'ledger_identity', a.ledger_identity, 'external_key', a.external_key,
                   'actor_id', a.actor_id, 'attested_at', a.attested_at) ORDER BY a.attested_at, a.id), '[]')
                   FROM public.tfai_posting_attestation a WHERE a.proposal_id = v_id),
    'readbacks', public.tfai_tool_readback_list(p)->'readbacks');
END
$fn$;

-- ---------------------------------------------------------------- UI.04 statements, balance formula, coverage
CREATE FUNCTION public.tfai_tool_statement_coverage(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_acct uuid := public.tfai_uuid(p->>'account_id');
  s record;
  v_max date;
  v_max_id uuid;
  stmts jsonb := '[]'::jsonb;
  v_gaps jsonb := '[]'::jsonb;
  v_overlaps jsonb := '[]'::jsonb;
BEGIN
  PERFORM 1 FROM public.tfai_account WHERE id = v_acct;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  FOR s IN SELECT * FROM public.tfai_statement WHERE account_id = v_acct ORDER BY period_start, period_end, imported_at, id LOOP
    stmts := stmts || jsonb_build_object('statement_id', s.id, 'period_start', s.period_start, 'period_end', s.period_end,
      'opening_minor', s.opening_minor, 'closing_minor', s.closing_minor, 'computed_closing_minor', s.computed_closing_minor,
      'balance_state', s.balance_state, 'currency', s.currency,
      'balance_formula', s.opening_minor || ' + ' || (s.computed_closing_minor - s.opening_minor) || ' = '
                         || s.computed_closing_minor || ' (closing ' || s.closing_minor || ')');
    IF v_max IS NOT NULL AND s.period_start > v_max + 1 THEN
      v_gaps := v_gaps || jsonb_build_object('from', v_max + 1, 'to', s.period_start - 1);
    ELSIF v_max IS NOT NULL AND s.period_start <= v_max THEN
      v_overlaps := v_overlaps || jsonb_build_object('from', s.period_start, 'to', least(v_max, s.period_end),
                                                 'statement_ids', jsonb_build_array(v_max_id, s.id));
    END IF;
    IF v_max IS NULL OR s.period_end > v_max THEN
      v_max := s.period_end;
      v_max_id := s.id;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('account_id', v_acct, 'statements', stmts, 'gaps', v_gaps, 'overlaps', v_overlaps);
END
$fn$;

-- ---------------------------------------------------------------- UI.10 exception register filters
CREATE OR REPLACE FUNCTION public.tfai_tool_exception_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_status text := coalesce(p->>'status', 'OPEN');
BEGIN
  IF v_status NOT IN ('OPEN', 'RESOLVED', 'ALL') OR coalesce(p->>'risk', 'INFO') NOT IN ('INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
     OR (p->>'subject_id' IS NOT NULL AND public.tfai_uuid(p->>'subject_id') IS NULL)
     OR (p->>'subject_type' IS NOT NULL AND p->>'subject_type' !~ '^[A-Z_]{1,40}$') THEN
    RAISE EXCEPTION 'E-INPUT-FILTER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN (SELECT jsonb_build_object('exceptions', coalesce(jsonb_agg(jsonb_build_object(
           'exception_id', e.id, 'code', e.code, 'risk', e.risk, 'status', e.status,
           'subject_type', e.subject_type, 'subject_id', e.subject_id, 'raised_by_kind', e.raised_by_kind,
           'raised_at', e.raised_at, 'resolution_reason', e.resolution_reason, 'evidence_refs', e.evidence_refs)
           ORDER BY e.status, e.raised_at DESC), '[]'))
    FROM (SELECT * FROM public.tfai_exception
           WHERE (v_status = 'ALL' OR status = v_status)
             AND (p->>'risk' IS NULL OR risk = p->>'risk')
             AND (p->>'subject_type' IS NULL OR subject_type = p->>'subject_type')
             AND (p->>'subject_id' IS NULL OR subject_id = public.tfai_uuid(p->>'subject_id'))
           ORDER BY status, raised_at DESC LIMIT 500) e);
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_new_token', 'tfai_token_sha', 'tfai_tool_company_list', 'tfai_tool_company_create',
                'tfai_tool_company_create_client', 'tfai_tool_invitation_accept', 'tfai_tool_member_invite',
                'tfai_tool_membership_change', 'tfai_tool_member_list', 'tfai_tool_worklist', 'tfai_tool_proposal_history',
                'tfai_tool_statement_coverage') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('company_list', 'tfai_tool_company_list', false, 'DENY_COMPANY_LIST', NULL, NULL, true, NULL,
   'Companies where the caller has an ACTIVE membership, with the caller''s role (company switcher).'),
  ('company_create', 'tfai_tool_company_create', false, 'DENY_COMPANY_CREATE', NULL, NULL, false, NULL,
   'Create an own company (COMPANY_CREATE entitlement); the caller becomes its Owner.'),
  ('company_create_client', 'tfai_tool_company_create_client', false, 'DENY_CLIENT_COMPANY_CREATE', NULL, NULL, false, NULL,
   'CPA: create a client company pending its first Owner; returns the one-time Owner invitation token.'),
  ('invitation_accept', 'tfai_tool_invitation_accept', false, 'DENY_ACCEPT_INVITATION', NULL, NULL, false, NULL,
   'Accept an invitation addressed to the caller''s verified email.'),
  ('member_invite', 'tfai_tool_member_invite', true, 'DENY_INVITE_MEMBER', NULL, NULL, false, 'MANAGE_MEMBERSHIP',
   'Owner: invite an Owner or a CPA; returns the one-time token.'),
  ('membership_change', 'tfai_tool_membership_change', true, 'DENY_CHANGE_MEMBERSHIP', 'membership', 'membership_id', false,
   'MANAGE_MEMBERSHIP', 'Owner: revoke a membership or change its role (Owner or CPA).'),
  ('member_list', 'tfai_tool_member_list', true, 'DENY_MEMBER_READ', NULL, NULL, true, NULL,
   'Members and, for an Owner or their creator, invitations with their state.'),
  ('worklist', 'tfai_tool_worklist', true, 'DENY_WORKLIST_READ', NULL, NULL, true, NULL,
   'Company home: what needs attention, snapshot age, statement balances with as_of, and the caller''s allowed tools.'),
  ('proposal_history', 'tfai_tool_proposal_history', true, 'DENY_PROPOSAL_READ', 'proposal', 'proposal_id', true, NULL,
   'Proposal versions, confirmations (actionable, superseded with reason, consumed), attestations and readbacks.'),
  ('statement_coverage', 'tfai_tool_statement_coverage', true, 'DENY_STATEMENT_READ', 'account', 'account_id', true, NULL,
   'Statements of an account with the balance formula, coverage gaps and overlaps.');
