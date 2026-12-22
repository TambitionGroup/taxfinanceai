-- Correction found while the first-use steps were checked against the deployed release (2026-12-22; FSD 1.0 Part B FU-2,
-- FU-3 item 4, FU-17, FU-18; LED-002, LED-010, SRC-007; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-USE-001   a ledger export that came in through the Drive intake could not be imported. K3 gives every CSV of
--                    the automation agent the kind STATEMENT_CSV (tfai_intake_kind: the agent knows the media type only),
--                    the kind never changes, and snapshot_import, ledger_report_import and trial_balance_import took
--                    LEDGER_SNAPSHOT only (E-INPUT-KIND). Now the first import decides the use of such a file:
--                      - the three ledger imports also take a CSV registered by the agent that no statement was
--                        imported from;
--                      - statement_import refuses a CSV that a ledger import has used (E-INPUT-KIND), so one file is
--                        never both a statement and a ledger export;
--                      - a file whose kind the user declared (source_candidate, the Operator path) keeps the R0 rule;
--                      - both sides take one lock per source, so two imports at the same time cannot both use it.
--                    The kind of the source record is not changed.
--
-- The statement and the ledger export import are code of the registered parser (WP-03: a parser version names one
-- code, tfai_parser_current refuses any other): CSV@3 = CSV@2 with this check. CSV@2 is retired; its records keep its
-- name. What a file is read as does not change.
--
-- Every tool keeps its name and signature. One new internal function. Schema head 37. Reversible; no table changes.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_source_use_do(p_company uuid, p_source uuid, p_use text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text;
  v_agent boolean;
  v_ok boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-use:' || p_company || ':' || p_source, 0));
  SELECT s.kind, coalesce(v.verifier_kind = 'APPS_SCRIPT', false) INTO v_kind, v_agent
    FROM public.tfai_source_record s
    LEFT JOIN public.tfai_verification_receipt v ON v.company_id = s.company_id AND v.id = s.decided_receipt_id
   WHERE s.company_id = p_company AND s.id = p_source;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF p_use = 'LEDGER' THEN
    v_ok := v_kind = 'LEDGER_SNAPSHOT'
         OR (v_kind = 'STATEMENT_CSV' AND v_agent
             AND NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = p_source));
  ELSE
    v_ok := v_kind = 'STATEMENT_CSV'
         AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report t WHERE t.company_id = p_company AND t.source_id = p_source)
         AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot t WHERE t.company_id = p_company AND t.source_id = p_source);
  END IF;
  IF NOT v_ok THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_source_use_do(uuid, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_source_use_do(uuid, uuid, text) TO tfai_app;

DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_tool_snapshot_import(jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_r0_statement_import(jsonb)', $a$IF src.kind <> 'STATEMENT_CSV' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;  -- S03R-04$a$,
     $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'STATEMENT');  -- S03R-04, REL-R1-USE-001$a$]];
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

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- CSV@3. After a reverse and a new install, the retired CSV@3 row its records name is active again only if the code is
-- the same code; otherwise the install stops (as WP-03 increment E does for CSV@2).
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 2;
DO $do$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = 'CSV' AND version = 3;
  IF FOUND AND public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE: the retired parser CSV@3 names other code; the REL-R1-USE-001 migration stops';
  END IF;
END
$do$;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 3;
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 3, 'CSV', q.f, public.tfai_parser_code_sha256(q.f), 'ACTIVE'
  FROM (SELECT functions || 'public.tfai_source_use_do(uuid,uuid,text)'::text AS f
          FROM public.tfai_parser WHERE id = 'CSV' AND version = 2) q
 WHERE NOT EXISTS (SELECT 1 FROM public.tfai_parser WHERE id = 'CSV' AND version = 3);

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 37;
UPDATE public.tfai_instance SET schema_head = 37;
