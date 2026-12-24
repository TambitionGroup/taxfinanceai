-- Reverse of inbox_private.sql (schema head 47)
UPDATE public.tfai_tool SET description = left(description, strpos(description, ' A new account needs an account_id made') - 1)
 WHERE name = 'settings_submit';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_folder_hint(text)',
$a$('cpa report', 'CPA_REPORT'),
             ('cra report', 'CRA_REPORT'), ('cpa worksheet', 'CPA_REPORT'), ('cra notice', 'CRA_REPORT'),
             ('corporation document', 'CORPORATION'), ('corporate document', 'CORPORATION'),
             ('company information', 'CORPORATION'), ('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP')) k(name, kind)$a$,
$a$('cpa report', 'CPA_REPORT'),
             ('cra report', 'CRA_REPORT')) k(name, kind)$a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$'Corporation', 'CPA-report', 'CRA-report', 'Tax-Form'));$a$,
$a$'Corporation', 'CPA-report', 'CRA-report'));$a$],
    ['public.tfai_intake_folders(uuid, uuid)',
$a$'registered', q.registered, 'refused', q.refused, 'failed', q.failed,
                              'not_read', public.tfai_folder_private(q.folder))$a$,
$a$'registered', q.registered, 'refused', q.refused, 'failed', q.failed)$a$],
    ['public.tfai_intake_count(uuid)',
$a$FROM public.tfai_intake_item WHERE request_id = p_request
             AND NOT (revision = 'folder' AND coalesce(error_code, '') = 'E-INTAKE-FOLDER-PAYROLL')) c$a$,
$a$FROM public.tfai_intake_item WHERE request_id = p_request) c$a$],
    ['public.tfai_agent_source_register(uuid, jsonb)',
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  PERFORM public.tfai_intake_not_private(v_cid, v_req, v_inbox ->> 'file_id');
$a$,
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
$a$],
    ['public.tfai_agent_native_source_register(uuid, jsonb)',
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
$a$,
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
$a$]];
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

DROP FUNCTION public.tfai_intake_not_private(uuid, uuid, text), public.tfai_folder_private(text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 47;
UPDATE public.tfai_instance SET schema_head = 47;
