-- Reverse of wp09a_agent.sql: the signed tools, the FU-1 check, the agent key and nonce tables; the tfai_backup login
-- gets the five internal functions back; schema head 7. Refused (E-BK-REFUSED-HISTORY) once a refusal is recorded in
-- the backup history: that history is kept, so such a database is not migrated back.
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_run WHERE outcome IN ('REFUSED', 'PRUNE_AUTHORIZED', 'PRUNED')) THEN
    RAISE EXCEPTION 'E-BK-REFUSED-HISTORY: tfai_bk.backup_run holds REFUSED, PRUNE_AUTHORIZED or PRUNED rows; this database is not migrated back';
  END IF;
END
$chk$;
SET LOCAL ROLE tfai_bk_owner;
GRANT EXECUTE ON FUNCTION tfai_bk.begin(uuid, integer), tfai_bk.part(uuid, uuid, text, integer),
  tfai_bk.manifest(uuid, uuid), tfai_bk.complete(uuid, uuid, jsonb), tfai_bk.release(uuid, uuid, jsonb) TO tfai_backup;
DROP FUNCTION tfai_bk.agent_backup_begin(jsonb, jsonb, text), tfai_bk.agent_backup_part(jsonb, jsonb, text),
  tfai_bk.agent_backup_manifest(jsonb, jsonb, text), tfai_bk.agent_backup_complete(jsonb, jsonb, text),
  tfai_bk.agent_backup_release(jsonb, jsonb, text), tfai_bk.agent_backup_prune(jsonb, jsonb, text),
  tfai_bk.agent_entry(text, jsonb, jsonb, text), tfai_bk.prune(uuid, uuid, text, boolean), tfai_bk.retention(),
  tfai_bk.installation_year_end(), tfai_bk.fiscal_year(date, text),
  tfai_bk.abandon_revoked(uuid), tfai_bk.staged(uuid), tfai_bk.agent_args_ok(text, text), tfai_bk.json_uuid(jsonb),
  tfai_bk.json_int(jsonb);
RESET ROLE;
DROP FUNCTION tfai_bk.agent_register(text, boolean);
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_agent_check(jsonb, text, text, jsonb, text, boolean);
RESET ROLE;
REVOKE SELECT ON public.tfai_agent FROM tfai_svc;
DROP TABLE public.tfai_agent_nonce, public.tfai_agent_secret;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_agent_secret', 'tfai_agent_nonce');
ALTER TABLE tfai_bk.backup_set DROP CONSTRAINT backup_set_pruned_authorized, DROP CONSTRAINT backup_set_pruned_released;
ALTER TABLE tfai_bk.backup_set DROP COLUMN pruned_at, DROP COLUMN prune_authorized_at;
ALTER TABLE tfai_bk.backup_run DROP CONSTRAINT backup_run_outcome_check;
ALTER TABLE tfai_bk.backup_run ADD CONSTRAINT backup_run_outcome_check CHECK (outcome IN (
  'MATERIALIZED', 'SKIPPED_UNCHANGED', 'UPLOADING', 'COMPLETE', 'RELEASED', 'ABANDONED', 'STAGING_CLEARED'));
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 7;
UPDATE public.tfai_instance SET schema_head = 7;
