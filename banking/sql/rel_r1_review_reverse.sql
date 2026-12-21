-- Reverse of rel_r1_review.sql: the WP-05 and WP-06 functions as they were at schema head 33. No table, nothing to keep.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure);
  a text := $a$coalesce(o.dates, '[]'::jsonb) || coalesce(n.dates, '[]'::jsonb)$a$;
  b text := $a$coalesce(o.dates, n.dates)$a$;
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 2 THEN
    RAISE EXCEPTION 'rel_r1_review reverse: anchor not found twice in tfai_ledger_compare_do';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_ledger_entry_change(p_old text, p_new text, p_old_sha text, p_new_sha text,
                                                           p_dates jsonb, p_from date, p_to date) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_old IS NOT NULL AND p_new IS NOT NULL THEN
                CASE WHEN p_old_sha = p_new_sha THEN 'UNCHANGED' ELSE 'CHANGED' END
              WHEN (p_dates ->> 0)::date >= p_from AND (p_dates ->> -1)::date <= p_to THEN
                CASE WHEN p_old IS NULL THEN 'ADDED' ELSE 'REMOVED' END
              ELSE 'EXCLUDED' END
$fn$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_resolve_do(uuid, bigint, jsonb)'::regprocedure);
  a text := $a$
         OR it.evidence ? 'not_observed'  -- REL-R1-REV-002$a$;
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'rel_r1_review reverse: anchor not found once in tfai_recon_resolve_do';
  END IF;
  EXECUTE replace(d, a, '');
END
$do$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_run_do(uuid, bigint, jsonb)'::regprocedure);
  s int := position('  -- REL-R1-REV-002: an outstanding row the export no longer has' IN d);
  e int := position('  -- pass 1 Exact (lines that are not transfers)' IN d);
  a text := $a$ WHERE l_date[s] <= v_me
                                     AND NOT (inp -> 'rows' -> (s - 1)) ? 'not_observed'), 0);  -- REL-R1-REV-002$a$;
  b text := $a$ WHERE l_date[s] <= v_me), 0);$a$;
BEGIN
  IF s = 0 OR e <= s OR (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'rel_r1_review reverse: anchor not found in tfai_recon_run_do';
  END IF;
  EXECUTE replace(left(d, s - 1) || substr(d, e), a, b);
END
$do$;
DROP FUNCTION public.tfai_recon_inputs(uuid, uuid, date), public.tfai_recon_report_of(uuid, uuid, boolean),
  public.tfai_recon_hold_attribution(uuid, uuid, uuid, date);
ALTER FUNCTION public.tfai_recon_inputs_wp05(uuid, uuid, date) RENAME TO tfai_recon_inputs;
ALTER FUNCTION public.tfai_recon_report_of_wp06f(uuid, uuid, boolean) RENAME TO tfai_recon_report_of;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 33;
UPDATE public.tfai_instance SET schema_head = 33;
