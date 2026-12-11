-- TFAI-MVP-REV-CHATGPT-016 R16-B01: the release gate covers every evidence snapshot the release checks of this
-- company and backup actually rely on. tfai_tool_company_release may discharge a restored READBACK obligation with a
-- MATCH of an earlier fresh post-restore snapshot (the REV-012 fallback) and records the snapshot it used in
-- tfai_release_check.snapshot_id; the gate now requires the source of each such snapshot recoverable, with the
-- release snapshot's source and the obligation proposals' lineage, in the release transaction. The fallback is kept
-- when its evidence is recoverable. Executed by tfai_migrator; the function stays owned by tfai_svc (H-2 I-2);
-- signature, trigger and grants unchanged.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_gate_release() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT (NEW.state = 'RELEASED' AND OLD.state IS DISTINCT FROM 'RELEASED') THEN
    RETURN NEW;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_sweep_run r WHERE r.company_id = NEW.company_id AND r.mode = 'RESTORE'
                    AND r.backup_id = NEW.backup_id AND r.complete) THEN
    RAISE EXCEPTION 'E-RESTORE-SWEEP-REQUIRED' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_require_recoverable(public.tfai_restore_sources(NEW.company_id)
    || ARRAY(SELECT s.source_id FROM public.tfai_ledger_snapshot s
              WHERE s.company_id = NEW.company_id AND s.id = NEW.release_snapshot_id)
    -- R16-B01: the snapshots the release checks of this company and backup relied on (fallback MATCH included)
    || ARRAY(SELECT s.source_id FROM public.tfai_release_check c
               JOIN public.tfai_ledger_snapshot s ON s.company_id = c.company_id AND s.id = c.snapshot_id
              WHERE c.company_id = NEW.company_id AND c.backup_id = NEW.backup_id));
  RETURN NEW;
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
