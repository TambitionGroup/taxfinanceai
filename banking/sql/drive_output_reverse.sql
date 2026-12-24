-- Reverse of drive_output.sql: the functions as they were at schema head 49. The orders, the requirements and the event log are
-- dropped with their tables; the files and documents already in the Owner's Google Drive stay where they are.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_requirement) THEN
    RAISE EXCEPTION 'E-REQUIREMENT-HISTORY: requirements of the user exist; the WP-12 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name IN ('output_request', 'output_list', 'requirement_add', 'requirement_change', 'requirement_list',
  'log_add', 'log_correct', 'log_close', 'log_list');
DROP TRIGGER tfai_audit_event_to_log ON public.tfai_audit_event;
DROP TRIGGER tfai_intake_request_to_log ON public.tfai_intake_request;
DROP FUNCTION tfai_bk.desk_wake(jsonb, text);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found']
    WHEN 'agent_desk_next' THEN ARRAY[]::text[]
    WHEN 'agent_desk_ack' THEN ARRAY['folders', 'notes', 'output'] END;$a$,
$a$    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found'] END;$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$  ELSIF p_method = 'agent_desk_ack' THEN
    RETURN public.tfai_desk_ack_ok(b);
  ELSIF p_method = 'agent_setup' THEN$a$,
$a$  ELSIF p_method = 'agent_setup' THEN$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$WHEN p_method IN ('agent_roots', 'agent_run_requests', 'agent_desk_next', 'agent_desk_ack') THEN$a$,
$a$WHEN p_method IN ('agent_roots', 'agent_run_requests') THEN$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$'agent_container_close', 'agent_setup', 'agent_desk_next', 'agent_desk_ack')$a$,
$a$'agent_container_close', 'agent_setup')$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$      WHEN 'agent_setup' THEN public.tfai_agent_setup(v_agent, b)
      WHEN 'agent_desk_next' THEN public.tfai_agent_desk_next(v_agent)
      WHEN 'agent_desk_ack' THEN public.tfai_agent_desk_ack(v_agent, b) END;$a$,
$a$      WHEN 'agent_setup' THEN public.tfai_agent_setup(v_agent, b) END;$a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$ n WHERE n <> '' AND NOT public.tfai_folder_reserved(n));$a$,
$a$ n WHERE n <> '');$a$],
    ['public.tfai_create_company(text)',
$a$    RAISE EXCEPTION 'E-INPUT-NAME' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_folder_reserved(v_name) THEN RAISE EXCEPTION 'E-COMPANY-NAME-RESERVED' USING ERRCODE = 'TFA01'; END IF;$a$,
$a$    RAISE EXCEPTION 'E-INPUT-NAME' USING ERRCODE = 'TFA01';
  END IF;$a$]];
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

DROP FUNCTION public.tfai_text_has_sin(text), public.tfai_note_mask(text), public.tfai_note_text(jsonb, text, int, boolean), public.tfai_log_rule(text, jsonb),
  public.tfai_log_put(uuid, text, text, text, boolean, text, text, bigint, bigint), public.tfai_log_fault_over(uuid, text), public.tfai_audit_to_log(), public.tfai_intake_to_log(),
  public.tfai_log_json(public.tfai_event_log), public.tfai_log_entry(uuid, jsonb), public.tfai_log_text(jsonb, text, boolean), public.tfai_for_all(jsonb),
  public.tfai_log_write_do(uuid, bigint, text, jsonb), public.tfai_log_list_do(uuid, bigint, jsonb), public.tfai_requirement_json(public.tfai_requirement),
  public.tfai_requirement_write_do(uuid, bigint, text, jsonb), public.tfai_requirement_list_do(uuid, bigint, jsonb), public.tfai_output_kinds(),
  public.tfai_output_totals(jsonb), public.tfai_output_order(uuid, bigint, text, int, text, jsonb), public.tfai_output_json(public.tfai_output),
  public.tfai_report_missing_documents(uuid, int, public.tfai_fiscal_period), public.tfai_output_period(uuid, jsonb), public.tfai_desk_home(uuid),
  public.tfai_desk_folder(uuid, text, text), public.tfai_desk_folders(uuid[], text), public.tfai_desk_notes(), public.tfai_output_failed(uuid, uuid, text),
  public.tfai_agent_desk_next(uuid), public.tfai_agent_desk_ack(uuid, jsonb), public.tfai_desk_ack_ok(jsonb), public.tfai_desk_wake(jsonb, text),
  public.tfai_output_request_do(uuid, bigint, jsonb), public.tfai_output_list_do(uuid, bigint, jsonb), public.tfai_folder_reserved(text),
  public.tfai_tool_output_request(jsonb), public.tfai_tool_output_list(jsonb), public.tfai_tool_requirement_add(jsonb), public.tfai_tool_requirement_change(jsonb),
  public.tfai_tool_requirement_list(jsonb), public.tfai_tool_log_add(jsonb), public.tfai_tool_log_correct(jsonb), public.tfai_tool_log_close(jsonb),
  public.tfai_tool_log_list(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_drive_folder', 'tfai_output', 'tfai_requirement', 'tfai_event_log');
DROP TABLE public.tfai_event_log, public.tfai_requirement, public.tfai_output, public.tfai_drive_folder;
ALTER TABLE public.tfai_agent DROP COLUMN desk_wake_at, DROP COLUMN desk_wake_result;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 49;
UPDATE public.tfai_instance SET schema_head = 49;
