-- Reverse of two_role_call.sql: the three functions as they were at schema head 61.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_call_guard(uuid, bigint)',
$a$    RAISE EXCEPTION 'E-CALL-CONTEXT' USING ERRCODE = 'TFA01';
  END IF;
  -- the second lock for a client: the function behind a tool that is closed to clients does not work for one either
  IF public.tfai_is_client(v.user_id) AND NOT EXISTS (SELECT 1 FROM public.tfai_tool t WHERE t.name = v.tool AND t.client_use <> 'NO') THEN
    RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01';
  END IF;
$a$,
$a$    RAISE EXCEPTION 'E-CALL-CONTEXT' USING ERRCODE = 'TFA01';
  END IF;
$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  PERFORM set_config('app.company_id', '', true);
  -- two kinds of users: a client's call goes no further than the tools opened to clients, whatever the page shows
  IF public.tfai_is_client(v_uid) THEN
    IF t.client_use = 'NO' THEN
      PERFORM public.tfai_deny(t.deny_action, 'tool:' || p_tool, 'E-AUTH-ROLE', jsonb_build_object('tool', p_tool));
      RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-ROLE');
    END IF;
    PERFORM set_config('app.client_use', t.client_use, true);
  ELSE
    PERFORM set_config('app.client_use', '', true);
  END IF;
$a$,
$a$  PERFORM set_config('app.company_id', '', true);
$a$],
    ['public.tfai_require(text)',
$a$  -- a client passes only inside a tool that is open to clients (tfai_tool.client_use, set for this call by tfai_api_call)
  IF NOT v_role = ANY (a.roles) AND NOT (v_role = 'CLIENT' AND coalesce(current_setting('app.client_use', true), '') IN ('READ', 'WRITE')) THEN$a$,
$a$  IF NOT v_role = ANY (a.roles) THEN$a$]];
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
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
