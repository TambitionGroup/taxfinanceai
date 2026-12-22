-- Reverse of rel_r1_use.sql: the four imports as they were at schema head 36. No table, nothing to keep.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_tool_snapshot_import(jsonb)', $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_r0_statement_import(jsonb)', $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'STATEMENT');  -- S03R-04, REL-R1-USE-001$a$,
     $a$IF src.kind <> 'STATEMENT_CSV' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;  -- S03R-04$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs LOOP
    d := pg_get_functiondef(x[1]::regprocedure);
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-USE-001 patch of %: the anchor is not found exactly once', x[1];
    END IF;
    EXECUTE replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_source_use_do(uuid, uuid, text);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- CSV@2 is the active parser again; the row of CSV@3 stays, retired, with any PARSER records that name it
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 3;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 2;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 36;
UPDATE public.tfai_instance SET schema_head = 36;
