-- Reverse of wp05_report.sql: no reconciliation report; the close checklist as WP-04 left it (its RECONCILIATION
-- item NOT_YET_AVAILABLE, delivered by WP-05); schema head 25. Nothing is stored by this increment.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date),
  public.tfai_recon_close_item(uuid, jsonb, date, date), public.tfai_tool_reconciliation_report(jsonb),
  public.tfai_recon_report_do(uuid, jsonb), public.tfai_recon_month_state(uuid, uuid, date),
  public.tfai_recon_run_stale(uuid, uuid), public.tfai_recon_report_of(uuid, uuid, boolean),
  public.tfai_recon_report_items(uuid, uuid, text);
ALTER FUNCTION public.tfai_close_checklist_wp04(uuid, public.tfai_fiscal_period, date, date)
  RENAME TO tfai_close_checklist;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name = 'reconciliation_report';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 25;
UPDATE public.tfai_instance SET schema_head = 25;
