-- Reverse of wp04_periods.sql: no fiscal period rows, attribution functions or fiscal_period_list tool; schema head
-- 16. The rows are derived from the ACCEPTED company settings, which keep every period, and are rebuilt by the forward
-- migration; the reverse is refused once a period was FINALIZED or WITHDRAWN here (product rule 5: the schema never
-- drops business history; only the Owner's reset clears a company, after its verified backup).
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_fiscal_period WHERE status <> 'OPEN') THEN
    RAISE EXCEPTION 'E-PERIOD-HISTORY: finalized or withdrawn periods exist; the WP-04 increment A migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = 'fiscal_period_list';
DROP TRIGGER tfai_fiscal_period_on_settings ON public.tfai_settings_version;
DROP TRIGGER tfai_fiscal_period_on_settings_insert ON public.tfai_settings_version;
-- the functions that take or return the row type first, then the table with its triggers, then the guard
DROP FUNCTION public.tfai_tool_fiscal_period_list(jsonb), public.tfai_fiscal_period_list_do(uuid, jsonb),
  public.tfai_fiscal_period_json(public.tfai_fiscal_period), public.tfai_fiscal_period_writable(uuid, date),
  public.tfai_fiscal_period_require(uuid, date[]), public.tfai_fiscal_period_at(uuid, date),
  public.tfai_fiscal_period_on_settings(), public.tfai_fiscal_period_sync(uuid, jsonb, integer),
  public.tfai_fiscal_period_reason(text, date, date, date);
DROP TABLE public.tfai_fiscal_period;
DROP FUNCTION public.tfai_fiscal_period_guard();
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_fiscal_period';
DROP EXTENSION btree_gist;
DROP SCHEMA tfai_gist;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 16;
UPDATE public.tfai_instance SET schema_head = 16;
