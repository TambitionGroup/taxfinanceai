-- Reverse of wp06_compare.sql: no ledger comparison; schema head 29. Refused once a comparison exists (product rule 5:
-- the schema never drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_compare) THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: ledger comparisons exist; the WP-06 increment C migration is not reversed';
  END IF;
END
$chk$;
DROP FUNCTION public.tfai_tool_ledger_compare(jsonb), public.tfai_ledger_compare_do(uuid, bigint, jsonb),
  public.tfai_ledger_compare_json(public.tfai_ledger_compare, text),
  public.tfai_ledger_difference_json(public.tfai_ledger_difference),
  public.tfai_ledger_entry_attestation(uuid, uuid, text[], text[]), public.tfai_ledger_entries(uuid),
  public.tfai_ledger_entry_change(text, text, text, text, jsonb, date, date),
  public.tfai_date_ranges_outside(date, date, date, date);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name = 'ledger_compare';
DROP TABLE public.tfai_ledger_difference;
DROP TABLE public.tfai_ledger_compare;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_ledger_compare', 'tfai_ledger_difference');
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('ledger_compare_id', 'old_snapshot_id', 'entry_key', 'change',
  'accounts', 'amount_minor');
DELETE FROM public.tfai_exception_subject WHERE type = 'LEDGER_DIFFERENCE';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 29;
UPDATE public.tfai_instance SET schema_head = 29;
