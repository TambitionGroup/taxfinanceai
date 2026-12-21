-- Reverse of wp06_basis.sql: the outputs without the ledger basis; schema head 32. No table, nothing to keep.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_readback_run(uuid), public.tfai_snapshot_json(public.tfai_ledger_snapshot),
  public.tfai_ledger_change_json(public.tfai_ledger_change_request),
  public.tfai_ledger_report_json(public.tfai_ledger_report),
  public.tfai_ledger_compare_json(public.tfai_ledger_compare, text),
  public.tfai_recon_run_json(uuid, uuid), public.tfai_recon_report_of(uuid, uuid, boolean),
  public.tfai_recon_month_state(uuid, uuid, date);
ALTER FUNCTION public.tfai_recon_month_state_wp05(uuid, uuid, date) RENAME TO tfai_recon_month_state;
ALTER FUNCTION public.tfai_readback_run_r0(uuid) RENAME TO tfai_readback_run;
ALTER FUNCTION public.tfai_snapshot_json_r0(public.tfai_ledger_snapshot) RENAME TO tfai_snapshot_json;
ALTER FUNCTION public.tfai_ledger_change_json_wp06d(public.tfai_ledger_change_request) RENAME TO tfai_ledger_change_json;
ALTER FUNCTION public.tfai_ledger_report_json_wp06a(public.tfai_ledger_report) RENAME TO tfai_ledger_report_json;
ALTER FUNCTION public.tfai_ledger_compare_json_wp06c(public.tfai_ledger_compare, text) RENAME TO tfai_ledger_compare_json;
ALTER FUNCTION public.tfai_recon_run_json_wp05(uuid, uuid) RENAME TO tfai_recon_run_json;
ALTER FUNCTION public.tfai_recon_report_of_wp05(uuid, uuid, boolean) RENAME TO tfai_recon_report_of;
DO $do$
DECLARE
  a text := $a$'rows', public.tfai_opening_baseline_rows_shown(p_company, per.id),$a$;
  b text := $a$'rows', public.tfai_opening_baseline_rows(p_company, per.id),$a$;
  d text := pg_get_functiondef('public.tfai_opening_baseline_get_do(uuid, jsonb)'::regprocedure);
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'wp06_basis reverse: anchor not found once in tfai_opening_baseline_get_do';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;
DROP FUNCTION public.tfai_opening_baseline_rows_shown(uuid, uuid), public.tfai_ledger_basis_check(jsonb, text), public.tfai_ledger_basis_of_report(uuid, uuid),
  public.tfai_ledger_basis_of_snapshot(uuid, uuid), public.tfai_ledger_basis_report(public.tfai_ledger_report),
  public.tfai_ledger_basis_snapshot(public.tfai_ledger_snapshot);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 32;
UPDATE public.tfai_instance SET schema_head = 32;
