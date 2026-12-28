-- Limits 33 and 37 of step 3. The slips and reports that go by the calendar year reach the client's 99-From-CPA together with the fiscal year they belong to,
-- and the first year to process is named, like every fiscal year, by the year in which it begins. A value stored under the earlier rule stays valid.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_client_copies(uuid)',
$a$SELECT o.id, o.fiscal_year, f ->> 'file_id'$a$,
$a$SELECT DISTINCT o.id, o.fiscal_year, f ->> 'file_id'$a$],
    ['public.tfai_client_copies(uuid)',
$a$    JOIN public.tfai_output o ON o.company_id = d.company_id AND o.period_id = d.period_id AND$a$,
$a$    JOIN public.tfai_fiscal_period per ON per.company_id = d.company_id AND per.id = d.period_id
    JOIN public.tfai_output o ON o.company_id = d.company_id AND (o.period_id = d.period_id  -- a slip or a report of a calendar year names no fiscal year: it goes with the one that holds its 31 December
         OR (o.period_id IS NULL AND o.fiscal_year IN (SELECT y FROM public.tfai_tax_calendar_years(per) y) AND o.report IN (SELECT k.report FROM public.tfai_output_kinds() k WHERE k.basis <> 'EVENT'))) AND$a$],
    ['public.tfai_settings_check(jsonb, text[])',
$a$WHERE extract(year FROM (o->>'F-053')::date) = (fi->>'F-055')::int) THEN$a$,
$a$WHERE (fi->>'F-055')::int IN (extract(year FROM (o->>'F-052')::date), extract(year FROM (o->>'F-053')::date))) THEN$a$],
    ['public.tfai_settings_from_r0(uuid)',
$a$'F-055', extract(year FROM v_end)::int,$a$,
$a$'F-055', extract(year FROM v_start)::int,$a$],
    ['public.tfai_tool_profile_set(jsonb)',
$a$coalesce((c->'fiscal'->>'F-055')::int, extract(year FROM v_end)::int)$a$,
$a$coalesce((c->'fiscal'->>'F-055')::int, extract(year FROM v_start)::int)$a$],
    ['public.tfai_tool_profile_set(jsonb)',
$a$WHERE extract(year FROM (o->>'F-053')::date) = (c->'fiscal'->>'F-055')::int) THEN$a$,
$a$WHERE (c->'fiscal'->>'F-055')::int IN (extract(year FROM (o->>'F-052')::date), extract(year FROM (o->>'F-053')::date))) THEN$a$],
    ['public.tfai_tool_profile_set(jsonb)',
$a$c := jsonb_set(c, '{fiscal,F-055}', to_jsonb(extract(year FROM v_end)::int));$a$,
$a$c := jsonb_set(c, '{fiscal,F-055}', to_jsonb(extract(year FROM v_start)::int));$a$]];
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

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 74;
UPDATE public.tfai_instance SET schema_head = 74;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
