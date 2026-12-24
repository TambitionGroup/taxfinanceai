-- Payroll and timesheet folders of the Inbox are not read (OD-079; Operations Reference: payroll and SINs stay outside the
-- Inbox). K4 passes them over and names them; K3 registers no file listed in one. More folder names give a kind, among them one new kind, the tax
-- slips a company receives (T5 and others). No row
-- changes. The name test is wider than the kind on purpose: a folder that may hold payroll is left alone.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- The same expression as TFAI_IN.PRIVATE in agent/k4/intake.js
CREATE FUNCTION public.tfai_folder_private(p_folder text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_folder, '') ~* '(pay[^a-z/]*(roll|stub|slip)|time[^a-z/]*sheet)'
$fn$;

CREATE FUNCTION public.tfai_intake_not_private(p_company uuid, p_request uuid, p_file text) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_intake_item i WHERE i.company_id = p_company AND i.request_id = p_request
                AND i.file_id = p_file AND public.tfai_folder_private(i.folder)) THEN
    RAISE EXCEPTION 'E-INTAKE-FOLDER-PAYROLL' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_folder_hint(text)',
$a$('cpa report', 'CPA_REPORT'),
             ('cra report', 'CRA_REPORT')) k(name, kind)$a$,
$a$('cpa report', 'CPA_REPORT'),
             ('cra report', 'CRA_REPORT'), ('cpa worksheet', 'CPA_REPORT'), ('cra notice', 'CRA_REPORT'),
             ('corporation document', 'CORPORATION'), ('corporate document', 'CORPORATION'),
             ('company information', 'CORPORATION'), ('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP')) k(name, kind)$a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$'Corporation', 'CPA-report', 'CRA-report'));$a$,
$a$'Corporation', 'CPA-report', 'CRA-report', 'Tax-Form'));$a$],
    ['public.tfai_intake_folders(uuid, uuid)',
$a$'registered', q.registered, 'refused', q.refused, 'failed', q.failed)$a$,
$a$'registered', q.registered, 'refused', q.refused, 'failed', q.failed,
                              'not_read', public.tfai_folder_private(q.folder))$a$],
    ['public.tfai_intake_count(uuid)',
$a$FROM public.tfai_intake_item WHERE request_id = p_request) c$a$,
$a$FROM public.tfai_intake_item WHERE request_id = p_request
             AND NOT (revision = 'folder' AND coalesce(error_code, '') = 'E-INTAKE-FOLDER-PAYROLL')) c$a$],
    ['public.tfai_agent_source_register(uuid, jsonb)',
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
$a$,
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  PERFORM public.tfai_intake_not_private(v_cid, v_req, v_inbox ->> 'file_id');
$a$],
    ['public.tfai_agent_native_source_register(uuid, jsonb)',
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
$a$,
$a$    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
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

REVOKE ALL ON FUNCTION public.tfai_folder_private(text), public.tfai_intake_not_private(uuid, uuid, text) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- UL-045: what the caller has to bring for a new account
UPDATE public.tfai_tool SET description = description
  || ' A new account needs an account_id made by the caller: a new random UUID in lower-case letters.'
 WHERE name = 'settings_submit';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 48;
UPDATE public.tfai_instance SET schema_head = 48;
