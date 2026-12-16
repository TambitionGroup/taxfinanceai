-- Reverse of wp09a_backup.sql (tests that rebuild R0 rows undo the R1a migrations). tfai_migrator owns both schemas,
-- so dropping them also drops the functions tfai_bk_owner owns in them. The roles themselves are cluster objects of
-- ops/db/10_backup_roles.sql and stay.
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 6;
UPDATE public.tfai_instance SET schema_head = 6;
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_backup_lock_key(), public.tfai_op_table_rows(text), public.tfai_op_sequences()
  FROM tfai_bk_owner;
RESET ROLE;
DROP SCHEMA tfai_bk CASCADE;
DROP TABLE public.tfai_agent;
DROP EXTENSION pgcrypto;
DROP SCHEMA tfai_crypto;
DO $rev$
BEGIN
  EXECUTE format('REVOKE CONNECT ON DATABASE %I FROM tfai_bk_owner, tfai_backup', current_database());
END
$rev$;
