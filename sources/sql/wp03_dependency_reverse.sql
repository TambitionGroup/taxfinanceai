-- Reverse of wp03_dependency.sql: no dependency graph, walk, checks or dependency_status tool; the R0 approval,
-- posting instructions and workpaper export as before WP-03 increment C; schema head 12. The edges and CURRENT state
-- rows are derived from the consumer rows and are rebuilt by the forward migration; the reverse is refused while any
-- consumer version is STALE, BLOCKED or APPROVED_STALE, or a reconfirmation was required by a dependency change
-- (product rule 5: the schema never drops business history; only the Owner's reset clears a company, after its
-- verified backup).
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_dep_consumer WHERE dep_state <> 'CURRENT' OR approved_stale)
     OR EXISTS (SELECT 1 FROM public.tfai_validity_event WHERE reason = 'DEPENDENCY_CHANGED') THEN
    RAISE EXCEPTION 'E-DEPENDENCY-HISTORY: dependency history exists; the WP-03 increment C migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = 'dependency_status';
DROP TRIGGER tfai_dep_proposal_version ON public.tfai_proposal_version;
DROP TRIGGER tfai_dep_workpaper ON public.tfai_workpaper;
DROP TRIGGER tfai_dep_workpaper_line ON public.tfai_workpaper_line;
DROP TRIGGER tfai_dep_value ON public.tfai_extracted_value;
DROP TRIGGER tfai_dep_source ON public.tfai_source_record;
DROP TRIGGER tfai_dep_manual_record ON public.tfai_manual_record;
DROP TRIGGER tfai_dep_settings ON public.tfai_profile_version;
DROP TRIGGER tfai_dep_proposal ON public.tfai_proposal;
DROP TRIGGER tfai_dep_skill ON public.tfai_skill_version;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  IF v_dec = 'APPROVE' THEN
    PERFORM public.tfai_dep_check(pr.company_id, 'PROPOSAL', pr.id, pr.current_version_no);  -- WP-03 FU-15
  END IF;
  INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no$a$,
    $a$  INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_proposal_decide(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_tool_proposal_decide: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  PERFORM public.tfai_dep_check(public.tfai_ctx_company_id(), 'PROPOSAL', v_id,
                                (SELECT current_version_no FROM public.tfai_proposal WHERE id = v_id));  -- WP-03 FU-15
  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$,
    $a$  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_posting_instructions(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_tool_posting_instructions: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$'markdown', v_md, 'csv', v_csv,
                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id));$a$,
    $a$'markdown', v_md, 'csv', v_csv);$a$,
    $a$    || public.tfai_dep_workpaper_note(w.company_id, w.id)  -- WP-03 FU-15
    || 'Period: ' || w.period_start$a$,
    $a$    || 'Period: ' || w.period_start$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_workpaper_export(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_tool_workpaper_export: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_refusal_detail(p_detail text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  j jsonb;
BEGIN
  IF p_detail IS NULL OR p_detail !~ '^\{"[a-z_]+": ' THEN RETURN '{}'::jsonb; END IF;
  j := p_detail::jsonb;  -- set only by tfai_field_require and tfai_refuse, always a JSON object
  RETURN coalesce((SELECT jsonb_object_agg(k, CASE WHEN jsonb_typeof(j->k) = 'string' THEN to_jsonb(left(j->>k, 64))
                                                   ELSE j->k END)
                   FROM unnest(ARRAY['rule', 'field', 'param', 'fields', 'version_no', 'reason', 'row', 'column']) k
                  WHERE j ? k), '{}'::jsonb);
END
$fn$;

DROP FUNCTION public.tfai_tool_dependency_status(jsonb), public.tfai_dependency_status_do(uuid, jsonb),
  public.tfai_dep_workpaper_note(uuid, uuid), public.tfai_dep_workpaper(uuid, uuid),
  public.tfai_dep_check(uuid, text, uuid, integer), public.tfai_dep_verdict(uuid, text, uuid, integer),
  public.tfai_dep_on_producer(), public.tfai_dep_on_consumer(), public.tfai_dep_record(uuid, text, uuid, integer),
  public.tfai_dep_edge(uuid, text, uuid, integer, text, uuid, integer, text), public.tfai_dep_propagate(uuid, text, uuid),
  public.tfai_dep_as_producer(text), public.tfai_dep_refresh(uuid, text, uuid, integer, jsonb),
  public.tfai_dep_evaluate(uuid, text, uuid, integer), public.tfai_dep_rank(text),
  public.tfai_dep_producer_state(uuid, text, uuid, integer, text), public.tfai_dep_now(uuid, text, uuid);
RESET ROLE;
DROP TABLE public.tfai_dependency, public.tfai_dep_consumer;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_dep_sha(text), public.tfai_dependency_guard(), public.tfai_dep_consumer_guard();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_dependency', 'tfai_dep_consumer');
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_workpaper', 'tfai_workpaper_line', 'tfai_skill_version', 'tfai_task_run'] LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', t || '_svc_select', t);
    EXECUTE format('REVOKE SELECT ON public.%I FROM tfai_svc', t);
  END LOOP;
END
$do$;
ALTER TABLE public.tfai_validity_event DROP CONSTRAINT tfai_validity_event_reason_check;
ALTER TABLE public.tfai_validity_event ADD CONSTRAINT tfai_validity_event_reason_check CHECK (reason IN (
  'VERSION_CHANGED', 'CONFIRMER_REVOKED', 'CONFIRMER_ROLE_CHANGED', 'CONFIRMER_DEACTIVATED', 'PROFILE_CHANGED',
  'EXCEPTION_RAISED', 'RESTORE_RELEASE', 'WITHDRAWN'));

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 12;
UPDATE public.tfai_instance SET schema_head = 12;
