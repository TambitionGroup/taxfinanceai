-- Reverse of company_setup.sql: the functions as they were at schema head 46. A set-up that is still open is cancelled; the
-- closed ones stay as history (where there are any, the check on the scope holds for new rows only). Registered folders stay registered.
DELETE FROM public.tfai_tool WHERE name = 'company_setup_request';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- the rows are visible to it only (forced RLS)
UPDATE public.tfai_intake_request SET state = 'CANCELLED', closed_at = public.tfai_clock() WHERE scope = 'SETUP' AND closed_at IS NULL;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'agent_bind', 'company_setup_request',$a$,
$a$'agent_bind',$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$    'setup', (SELECT jsonb_build_object('request_id', s.id, 'state', s.state, 'requested_at', s.requested_at,
                       'closed_at', s.closed_at, 'last_error', s.last_error,
                       'process_now', s.closed_at IS NULL AND s.wake_attempts >= 3, 'result', s.setup - 'ask')
                FROM public.tfai_intake_request s WHERE s.company_id = p_company AND s.scope = 'SETUP'
               ORDER BY s.seq DESC LIMIT 1),
    -- the open request that is due a wake-up, the set-up of the company first
    'wake_request_id', public.tfai_intake_wake_due(p_company),
    'wake_due', public.tfai_intake_wake_due(p_company) IS NOT NULL));$a$,
$a$    'wake_due', EXISTS (SELECT 1 FROM o WHERE o.closed_at IS NULL AND o.wake_attempts < 3
                          AND coalesce(greatest(o.last_wake_at, o.last_progress_at), '-infinity')
                              <= public.tfai_clock() - interval '5 minutes')));$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$FROM public.tfai_intake_request r WHERE r.company_id = p_company AND r.scope <> 'SETUP'
$a$,
$a$FROM public.tfai_intake_request r WHERE r.company_id = p_company
$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b)
      WHEN 'agent_setup' THEN public.tfai_agent_setup(v_agent, b) END;$a$,
$a$      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b) END;$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$'agent_parse_source', 'agent_derived_register', 'agent_container_close', 'agent_setup')$a$,
$a$'agent_parse_source', 'agent_derived_register', 'agent_container_close')$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$  ELSIF p_method = 'agent_setup' THEN
    RETURN public.tfai_intake_int(b -> 'tops', 0, 1000) AND public.tfai_setup_found_ok(b -> 'found');
  ELSIF p_method = 'agent_parse_source' THEN$a$,
$a$  ELSIF p_method = 'agent_parse_source' THEN$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found']
$a$,
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present']
    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found'] END;$a$,
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present'] END;$a$]];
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

DROP FUNCTION public.tfai_tool_company_setup_request(jsonb), public.tfai_company_setup_do(uuid, bigint, jsonb),
  public.tfai_agent_setup(uuid, jsonb), public.tfai_intake_wake_due(uuid), public.tfai_setup_name(text), public.tfai_setup_found_ok(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_intake_request DROP CONSTRAINT tfai_intake_request_setup_check;
ALTER TABLE public.tfai_intake_request DROP COLUMN setup;
ALTER TABLE public.tfai_intake_request DROP CONSTRAINT tfai_intake_request_scope_check;
DO $do$
BEGIN
  ALTER TABLE public.tfai_intake_request ADD CONSTRAINT tfai_intake_request_scope_check
    CHECK (scope ~ '^(INBOX|INSTALLATION_UNASSIGNED|YEARLY:[0-9]{4})$');
EXCEPTION WHEN check_violation THEN  -- set-ups are on record: they stay, the check holds for new rows
  ALTER TABLE public.tfai_intake_request ADD CONSTRAINT tfai_intake_request_scope_check
    CHECK (scope ~ '^(INBOX|INSTALLATION_UNASSIGNED|YEARLY:[0-9]{4})$') NOT VALID;
END
$do$;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 46;
UPDATE public.tfai_instance SET schema_head = 46;
