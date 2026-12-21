-- Reverse of wp06_cpa.sql: no CPA adjustments, the close checklist of WP-05; schema head 31. Refused once an
-- adjustment exists (product rule 5: the schema never drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_cpa_adjustment) OR EXISTS (SELECT 1 FROM public.tfai_cpa_none) THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: CPA adjustments exist; the WP-06 increment E migration is not reversed';
  END IF;
END
$chk$;
DROP FUNCTION public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date),
  public.tfai_ledger_close_item(uuid, public.tfai_fiscal_period, jsonb);
ALTER FUNCTION public.tfai_close_checklist_wp05(uuid, public.tfai_fiscal_period, date, date)
  RENAME TO tfai_close_checklist;
DROP FUNCTION public.tfai_tool_cpa_adjustment_list(jsonb), public.tfai_tool_cpa_adjustment_record(jsonb),
  public.tfai_cpa_adjustment_list_do(uuid, jsonb), public.tfai_cpa_adjustments_of(uuid, uuid),
  public.tfai_cpa_adjustment_tax_line_do(uuid, bigint, uuid, uuid),
  public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb),
  public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment),
  public.tfai_cpa_adjustment_state_of(public.tfai_cpa_adjustment), public.tfai_cpa_decision_basis(uuid, jsonb),
  public.tfai_cpa_adjustment_withdraw_do(uuid, bigint, jsonb), public.tfai_cpa_none_of(uuid, uuid),
  public.tfai_cpa_none_declare_do(uuid, bigint, jsonb), public.tfai_decision_subject_cpa_adjustment(uuid, jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool = 'cpa_adjustment_record';  -- R1B-REV-012
DELETE FROM public.tfai_tool WHERE name IN ('cpa_adjustment_record', 'cpa_adjustment_list');
DROP TABLE public.tfai_cpa_none;
DROP TABLE public.tfai_cpa_adjustment_state;
DROP TABLE public.tfai_cpa_adjustment;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_cpa_adjustment', 'tfai_cpa_adjustment_state', 'tfai_cpa_none');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 31;
UPDATE public.tfai_instance SET schema_head = 31;
