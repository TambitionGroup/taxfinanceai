-- Reverse of wp03_trace.sql: no figure trace store; the DRAFT workpaper export as after WP-03 increment D1. The trace
-- rows are derived from the workpaper lines and the records they cite (build note D-26): applying the migration again
-- rebuilds them from the lines, so the reverse is not refused while they exist.
DELETE FROM public.tfai_tool WHERE name IN ('figure_trace', 'figure_attest');
DROP TRIGGER tfai_trace_workpaper_line ON public.tfai_workpaper_line;
DROP TABLE public.tfai_figure_attestation, public.tfai_figure_trace_link, public.tfai_figure_trace;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_figure_trace', 'tfai_figure_trace_link', 'tfai_figure_attestation');

-- the functions are owned by the K3 role: it patches the export back and drops its own functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1),
                            'trace', public.tfai_trace_json(w.company_id, w.id));$a$,
    $a$                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1));$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21
    || public.tfai_trace_md(w.company_id, w.id)  -- WP-03 FU-32$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21$a$,
    $a$  v_csv text;
  v_line integer;
BEGIN$a$,
    $a$  v_csv text;
BEGIN$a$,
    $a$  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;
  v_line := public.tfai_trace_missing(w.company_id, w.id);  -- WP-03 FU-32 item 3
  IF v_line IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-TRACE-MISSING', jsonb_build_object('row', v_line));
  END IF;$a$,
    $a$  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;$a$];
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

DROP FUNCTION public.tfai_tool_figure_attest(jsonb), public.tfai_figure_attest_do(uuid, bigint, jsonb),
  public.tfai_trace_attested(uuid, uuid), public.tfai_trace_amount_bearing(text),
  public.tfai_tool_figure_trace(jsonb), public.tfai_figure_trace_do(uuid, jsonb),
  public.tfai_trace_chain(uuid, uuid), public.tfai_trace_md(uuid, uuid), public.tfai_trace_json(uuid, uuid),
  public.tfai_trace_missing(uuid, uuid), public.tfai_trace_on_line(), public.tfai_trace_record(uuid, uuid),
  public.tfai_trace_link_exists(uuid, text, uuid), public.tfai_trace_amount(uuid, text, uuid, text),
  public.tfai_trace_immutable();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
