-- WP-09a backup layer, increment A (FSD 1.0 FU-7 and FU-8; TFAI-BDR-S3-001 §§2-6, 8, 9; OPS-009; ISSUE-0027).
-- Ported from the V-19 probe (docs/rereview/stage3/db_probe/backup_probe_v4.py, run 7 PASS) into a release migration.
--
--   tfai_crypto   pgcrypto in a schema of its own (USAGE: the backup owner role only)
--   tfai_bk       staging and control tables, owned by tfai_migrator
--   tfai_bk_owner owns the SECURITY DEFINER backup functions (search_path = pg_catalog, pg_temp; TimeZone UTC so
--                 every row text and hash is the same in any session)
--   tfai_backup   the login of K2's backup module: EXECUTE on begin, part, manifest, complete and release only
--   public.tfai_agent  minimal agent registry: the backup authority check (BDR §2); the HMAC secret and the K2
--                 authentication come with increment C
--
-- Needs the roles of ops/db/10_backup_roles.sql (E-BK-ROLES-MISSING otherwise). Executed by tfai_migrator.
-- Nothing in this file deletes a business row: the only removals are the two TRUNCATEs of the staging table
-- (release after the Drive re-verification; ciphertext of ABANDONED sets at the next begin), named in the
-- NFR-013 allow-list of tests/test_wp01_no_self_delete.py.

DO $pre$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_bk_owner' AND NOT rolcanlogin AND rolbypassrls AND NOT rolsuper)
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_backup' AND rolcanlogin AND NOT rolbypassrls AND NOT rolsuper) THEN
    RAISE EXCEPTION 'E-BK-ROLES-MISSING: run ops/db/10_backup_roles.sql as the installer before this migration (release/upgrade.md)';
  END IF;
  IF NOT pg_has_role(current_user, 'tfai_bk_owner', 'SET') THEN
    RAISE EXCEPTION 'E-BK-ROLES-MISSING: % cannot SET ROLE tfai_bk_owner; run ops/db/10_backup_roles.sql', current_user;
  END IF;
  IF pg_has_role(current_user, 'tfai_bk_owner', 'USAGE') THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: % inherits tfai_bk_owner; the membership must be WITH INHERIT FALSE', current_user;
  END IF;
  EXECUTE format('GRANT CONNECT ON DATABASE %I TO tfai_bk_owner, tfai_backup', current_database());
END
$pre$;

-- ---------------------------------------------------------------------------- pgcrypto
CREATE SCHEMA tfai_crypto;
REVOKE ALL ON SCHEMA tfai_crypto FROM PUBLIC;
CREATE EXTENSION pgcrypto WITH SCHEMA tfai_crypto;
GRANT USAGE ON SCHEMA tfai_crypto TO tfai_bk_owner;

-- ---------------------------------------------------------------------------- agent registry (minimal)
CREATE TABLE public.tfai_agent (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  label text NOT NULL CHECK (label ~ '^[A-Za-z0-9][A-Za-z0-9 ._-]{0,62}$'),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVOKED')),
  backup_authority boolean NOT NULL DEFAULT false,
  registered_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  CHECK ((status = 'REVOKED') = (revoked_at IS NOT NULL))
);
REVOKE ALL ON public.tfai_agent FROM PUBLIC;

-- ---------------------------------------------------------------------------- tfai_bk tables
CREATE SCHEMA tfai_bk;
REVOKE ALL ON SCHEMA tfai_bk FROM PUBLIC;

-- The installation's OpenPGP public key (BDR §8). One active key; older keys stay listed for the sets they encrypted.
CREATE TABLE tfai_bk.backup_key (
  key_no int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  fingerprint text NOT NULL UNIQUE CHECK (fingerprint ~ '^([0-9A-F]{40}|[0-9A-F]{64})$'),
  key_id text NOT NULL CHECK (key_id ~ '^[0-9A-F]{16}$'),   -- the encryption key id, as pgp_key_id() reports it
  armored text NOT NULL CHECK (armored LIKE '-----BEGIN PGP PUBLIC KEY BLOCK-----%'),
  registered_at timestamptz NOT NULL DEFAULT now(),
  active boolean NOT NULL DEFAULT true
);
CREATE UNIQUE INDEX backup_key_one_active ON tfai_bk.backup_key ((true)) WHERE active;

-- Capacity configuration (BDR §6): begin refuses when database size + heap estimate > headroom_pct of the limit.
CREATE TABLE tfai_bk.config (
  id smallint PRIMARY KEY CHECK (id = 1),
  storage_limit_bytes bigint NOT NULL CHECK (storage_limit_bytes >= 104857600),
  headroom_pct smallint NOT NULL CHECK (headroom_pct BETWEEN 50 AND 95),
  limit_source text NOT NULL CHECK (length(btrim(limit_source)) BETWEEN 1 AND 400),
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO tfai_bk.config VALUES (1, 1073741824, 85,
  'Neon Free plan: 1 GB of Postgres storage per project (neon.com/pricing, last updated 2026-12-14, read 2026-12-16); '
  'branch logical size limit 1,073,741,824 bytes (BDR §6). Re-read before deployment (Operator: tfai_bk config).', now());

-- The release's class list (BDR §9): every public table has exactly one class. An install check (tfai_bk.class_check,
-- run at the end of this migration and by every begin) fails when a table has no class or a class names no table.
-- STAGING is schema tfai_bk itself: never exported.
CREATE TABLE tfai_bk.table_class (
  tbl text PRIMARY KEY CHECK (tbl ~ '^[a-z_][a-z0-9_]{0,62}$'),
  class text NOT NULL CHECK (class IN ('BUSINESS_HISTORY', 'REINIT', 'EPHEMERAL_SESSION', 'LIVE_SESSION',
                                       'EPHEMERAL_NONCE', 'EPHEMERAL_CALL', 'CREDENTIAL')),
  reason text CHECK (reason IS NULL OR length(btrim(reason)) > 0),
  CHECK (class = 'BUSINESS_HISTORY' OR reason IS NOT NULL)
);
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('auth_group', 'BUSINESS_HISTORY', NULL),
  ('auth_group_permissions', 'BUSINESS_HISTORY', NULL),
  ('auth_permission', 'BUSINESS_HISTORY', NULL),
  ('auth_user', 'BUSINESS_HISTORY', NULL),
  ('auth_user_groups', 'BUSINESS_HISTORY', NULL),
  ('auth_user_user_permissions', 'BUSINESS_HISTORY', NULL),
  ('django_content_type', 'BUSINESS_HISTORY', NULL),
  ('django_migrations', 'BUSINESS_HISTORY', NULL),
  ('django_session', 'EPHEMERAL_SESSION', 'Django session rows; never backed up (R0 B-19); empty after restore'),
  ('tfai_account', 'BUSINESS_HISTORY', NULL),
  ('tfai_admission', 'BUSINESS_HISTORY', NULL),
  ('tfai_agent', 'REINIT', 'exported as history; every agent REVOKED after restore until the operator registers it again'),
  ('tfai_audit_event', 'BUSINESS_HISTORY', NULL),
  ('tfai_authority', 'BUSINESS_HISTORY', NULL),
  ('tfai_backup_attestation', 'BUSINESS_HISTORY', NULL),
  ('tfai_backup_coverage', 'BUSINESS_HISTORY', NULL),
  ('tfai_call_entry', 'EPHEMERAL_CALL', 'per-call entry handshake of tfai_api_call, kept one hour (R23)'),
  ('tfai_channel_key', 'CREDENTIAL', 'MCP grant-proof key (R24); the operator registers a new key after restore'),
  ('tfai_channel_nonce', 'EPHEMERAL_NONCE', 'MCP channel replay window, kept ten minutes (R25)'),
  ('tfai_checklist_item', 'BUSINESS_HISTORY', NULL),
  ('tfai_clock_override', 'BUSINESS_HISTORY', NULL),
  ('tfai_company', 'BUSINESS_HISTORY', NULL),
  ('tfai_company_key', 'BUSINESS_HISTORY', NULL),
  ('tfai_company_quarantine', 'BUSINESS_HISTORY', NULL),
  ('tfai_compliance_event', 'BUSINESS_HISTORY', NULL),
  ('tfai_confirmation', 'BUSINESS_HISTORY', NULL),
  ('tfai_connection', 'REINIT', 'exported as history; revoked_at set where NULL after restore (every AI host and web connection signs in again)'),
  ('tfai_cpa_authorization', 'BUSINESS_HISTORY', NULL),
  ('tfai_cpa_conclusion', 'BUSINESS_HISTORY', NULL),
  ('tfai_csv_mapping', 'BUSINESS_HISTORY', NULL),
  ('tfai_currency', 'BUSINESS_HISTORY', NULL),
  ('tfai_custody_binding', 'BUSINESS_HISTORY', NULL),
  ('tfai_custody_event', 'BUSINESS_HISTORY', NULL),
  ('tfai_custody_observation', 'BUSINESS_HISTORY', NULL),
  ('tfai_dcr_day', 'BUSINESS_HISTORY', NULL),
  ('tfai_delivery_attestation', 'BUSINESS_HISTORY', NULL),
  ('tfai_delivery_comparison', 'BUSINESS_HISTORY', NULL),
  ('tfai_deployment', 'BUSINESS_HISTORY', NULL),
  ('tfai_drill_execution', 'BUSINESS_HISTORY', NULL),
  ('tfai_drill_receipt', 'BUSINESS_HISTORY', NULL),
  ('tfai_drive_root', 'BUSINESS_HISTORY', NULL),
  ('tfai_economic_event', 'BUSINESS_HISTORY', NULL),
  ('tfai_entitlement', 'BUSINESS_HISTORY', NULL),
  ('tfai_event_member', 'BUSINESS_HISTORY', NULL),
  ('tfai_evidence_ref_key', 'BUSINESS_HISTORY', NULL),
  ('tfai_exception', 'BUSINESS_HISTORY', NULL),
  ('tfai_exception_subject', 'BUSINESS_HISTORY', NULL),
  ('tfai_export', 'BUSINESS_HISTORY', NULL),
  ('tfai_export_completion', 'BUSINESS_HISTORY', NULL),
  ('tfai_export_destination', 'BUSINESS_HISTORY', NULL),
  ('tfai_export_entry', 'BUSINESS_HISTORY', NULL),
  ('tfai_export_item', 'BUSINESS_HISTORY', NULL),
  ('tfai_export_readback', 'BUSINESS_HISTORY', NULL),
  ('tfai_field_rule', 'BUSINESS_HISTORY', NULL),
  ('tfai_instance', 'REINIT', 'exported; RESTORED_QUARANTINE, new instance_epoch and deploy_epoch + 1 after restore'),
  ('tfai_invitation', 'REINIT', 'exported as history; unconsumed invitations expired after restore'),
  ('tfai_invoice_delivery', 'BUSINESS_HISTORY', NULL),
  ('tfai_invoice_of_record', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_designation', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_row', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_snapshot', 'BUSINESS_HISTORY', NULL),
  ('tfai_manual_match', 'BUSINESS_HISTORY', NULL),
  ('tfai_manual_record', 'BUSINESS_HISTORY', NULL),
  ('tfai_membership', 'BUSINESS_HISTORY', NULL),
  ('tfai_offboarding', 'BUSINESS_HISTORY', NULL),
  ('tfai_op_operation', 'BUSINESS_HISTORY', NULL),
  ('tfai_op_operation_txn', 'EPHEMERAL_CALL', 'binds an Operator operation to a transaction id of the source cluster, kept one day (R23); a transaction id means nothing in another cluster (WP-09a builder decision)'),
  ('tfai_phase1_waiver', 'BUSINESS_HISTORY', NULL),
  ('tfai_posting_attestation', 'BUSINESS_HISTORY', NULL),
  ('tfai_product_template', 'BUSINESS_HISTORY', NULL),
  ('tfai_profile_version', 'BUSINESS_HISTORY', NULL),
  ('tfai_proposal', 'BUSINESS_HISTORY', NULL),
  ('tfai_proposal_version', 'BUSINESS_HISTORY', NULL),
  ('tfai_provider_policy', 'BUSINESS_HISTORY', NULL),
  ('tfai_readback', 'BUSINESS_HISTORY', NULL),
  ('tfai_release_check', 'BUSINESS_HISTORY', NULL),
  ('tfai_release_disposition', 'BUSINESS_HISTORY', NULL),
  ('tfai_restore_obligation', 'BUSINESS_HISTORY', NULL),
  ('tfai_rollback', 'BUSINESS_HISTORY', NULL),
  ('tfai_rollback_item', 'BUSINESS_HISTORY', NULL),
  ('tfai_secret_sentinel', 'BUSINESS_HISTORY', NULL),
  ('tfai_settings_change_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_settings_rendition', 'BUSINESS_HISTORY', NULL),
  ('tfai_settings_stale', 'BUSINESS_HISTORY', NULL),
  ('tfai_settings_version', 'BUSINESS_HISTORY', NULL),
  ('tfai_skill_activation', 'BUSINESS_HISTORY', NULL),
  ('tfai_skill_template', 'BUSINESS_HISTORY', NULL),
  ('tfai_skill_version', 'BUSINESS_HISTORY', NULL),
  ('tfai_source_batch', 'BUSINESS_HISTORY', NULL),
  ('tfai_source_record', 'BUSINESS_HISTORY', NULL),
  ('tfai_source_text', 'BUSINESS_HISTORY', NULL),
  ('tfai_statement', 'BUSINESS_HISTORY', NULL),
  ('tfai_sweep_run', 'BUSINESS_HISTORY', NULL),
  ('tfai_t2_output_kind', 'BUSINESS_HISTORY', NULL),
  ('tfai_task', 'BUSINESS_HISTORY', NULL),
  ('tfai_task_checkpoint', 'BUSINESS_HISTORY', NULL),
  ('tfai_task_run', 'BUSINESS_HISTORY', NULL),
  ('tfai_template_activation', 'BUSINESS_HISTORY', NULL),
  ('tfai_tool', 'BUSINESS_HISTORY', NULL),
  ('tfai_txn_line', 'BUSINESS_HISTORY', NULL),
  ('tfai_validity_event', 'BUSINESS_HISTORY', NULL),
  ('tfai_verification_receipt', 'BUSINESS_HISTORY', NULL),
  ('tfai_web_login', 'EPHEMERAL_SESSION', 'web sign-in state, kept ten minutes (R22, R23); empty after restore'),
  ('tfai_web_session', 'LIVE_SESSION', 'live web sessions; every user signs in again after restore'),
  ('tfai_workpaper', 'BUSINESS_HISTORY', NULL),
  ('tfai_workpaper_line', 'BUSINESS_HISTORY', NULL);

-- One staged set at most (OD-055): a set holds staging data while MATERIALIZED, UPLOADING or COMPLETE.
CREATE TABLE tfai_bk.backup_set (
  set_id uuid PRIMARY KEY,
  agent_id uuid NOT NULL,
  state text NOT NULL CHECK (state IN ('MATERIALIZED', 'UPLOADING', 'COMPLETE', 'RELEASED', 'ABANDONED')),
  created_at timestamptz NOT NULL,
  snapshot text NOT NULL,
  key_fingerprint text NOT NULL,
  schema_head integer NOT NULL,
  data_sha256 text NOT NULL CHECK (data_sha256 ~ '^[0-9a-f]{64}$'),
  last_audit_id bigint,
  manifest jsonb NOT NULL,
  manifest_sha256 text CHECK (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  cipher_bytes bigint NOT NULL CHECK (cipher_bytes >= 0),
  uploading_at timestamptz,
  completed_at timestamptz,
  drive_verified_at timestamptz,
  released_at timestamptz,
  abandoned_at timestamptz,
  restore_verified_at timestamptz,          -- RESTORE_VERIFIED is a flag on the set history (BDR §3), set by a drill
  CHECK ((state = 'COMPLETE' OR state = 'RELEASED') = (completed_at IS NOT NULL AND manifest_sha256 IS NOT NULL)
         OR state = 'ABANDONED')
);
CREATE UNIQUE INDEX backup_set_one_staged ON tfai_bk.backup_set ((true))
  WHERE state IN ('MATERIALIZED', 'UPLOADING', 'COMPLETE');

CREATE TABLE tfai_bk.backup_part (
  set_id uuid NOT NULL REFERENCES tfai_bk.backup_set (set_id),
  tbl text NOT NULL,
  part_no integer NOT NULL CHECK (part_no >= 0),
  nrows integer NOT NULL CHECK (nrows > 0),
  plain_sha256 text NOT NULL,
  cipher_sha256 text NOT NULL,
  cipher bytea NOT NULL,
  PRIMARY KEY (set_id, tbl, part_no)
);

-- Append-only history of the backup cycle (status view; BDR §4 "recorded").
CREATE TABLE tfai_bk.backup_run (
  run_no bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  agent_id uuid,
  outcome text NOT NULL CHECK (outcome IN ('MATERIALIZED', 'SKIPPED_UNCHANGED', 'UPLOADING', 'COMPLETE', 'RELEASED',
                                           'ABANDONED', 'STAGING_CLEARED')),
  set_id uuid,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb
);

REVOKE ALL ON ALL TABLES IN SCHEMA tfai_bk FROM PUBLIC;
GRANT USAGE ON SCHEMA tfai_bk TO tfai_bk_owner, tfai_backup;
GRANT SELECT ON tfai_bk.backup_key, tfai_bk.config, tfai_bk.table_class, tfai_bk.backup_run TO tfai_bk_owner;
GRANT SELECT, INSERT, UPDATE ON tfai_bk.backup_set TO tfai_bk_owner;
GRANT SELECT, INSERT, TRUNCATE ON tfai_bk.backup_part TO tfai_bk_owner;
GRANT INSERT ON tfai_bk.backup_run TO tfai_bk_owner;

-- ---------------------------------------------------------------------------- R0 grants (BDR §2; ISSUE-0027)
-- The fence key for begin; the R0 table and sequence readers for the Operator backup, which reads through
-- tfai_bk_owner when TFAI_BACKUP_DB_URL is the Operator's own login (operations/backup.py).
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_backup_lock_key(), public.tfai_op_table_rows(text), public.tfai_op_sequences()
  TO tfai_bk_owner;
RESET ROLE;

-- ---------------------------------------------------------------------------- definer functions
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

-- Shared advisory lock on the agent (revocation takes it exclusively; no UPDATE privilege needed, CX-05).
CREATE FUNCTION tfai_bk.agent_ok(p_agent uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || coalesce(p_agent::text, ''), 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent a WHERE a.id = p_agent AND a.status = 'ACTIVE' AND a.backup_authority) THEN
    RAISE EXCEPTION 'E-AGENT-NO-BACKUP-AUTHORITY';
  END IF;
END
$f$;

-- Install check: every public table has one class and every class row names a public table.
CREATE FUNCTION tfai_bk.class_check() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT jsonb_build_object(
    'missing', coalesce((SELECT jsonb_agg(c.relname::text ORDER BY c.relname) FROM pg_class c
                          WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
                            AND NOT EXISTS (SELECT 1 FROM tfai_bk.table_class k WHERE k.tbl = c.relname::text)), '[]'::jsonb),
    'stale', coalesce((SELECT jsonb_agg(k.tbl ORDER BY k.tbl) FROM tfai_bk.table_class k
                        WHERE NOT EXISTS (SELECT 1 FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace
                                             AND c.relkind IN ('r', 'p') AND c.relname::text = k.tbl)), '[]'::jsonb))
$f$;

-- The primary-key columns of a public table, in key order (E-BK-NO-PK when it has none).
CREATE FUNCTION tfai_bk.pk_columns(p_tbl text) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v text[];
BEGIN
  SELECT array_agg(a.attname::text ORDER BY k.ord) INTO v
    FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
   WHERE c.conrelid = format('public.%I', p_tbl)::regclass AND c.contype = 'p';
  IF v IS NULL THEN RAISE EXCEPTION 'E-BK-NO-PK: %', p_tbl; END IF;
  RETURN v;
END
$f$;

-- The primary-key order expression of a public table for alias p_alias: text columns in the "C" collation, so a set's
-- row order and every content hash are the same on any cluster, whatever its default collation.
CREATE FUNCTION tfai_bk.pk_order(p_tbl text, p_alias text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT string_agg(format('%s.%I', p_alias, a.attname) || CASE WHEN a.attcollation <> 0 THEN ' COLLATE "C"' ELSE '' END,
                    ', ' ORDER BY k.ord)
    FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
   WHERE c.conrelid = format('public.%I', p_tbl)::regclass AND c.contype = 'p'
$f$;

-- Rows and content hash of a public table, or of one company's rows in it: SHA-256 over the per-row SHA-256 (hex, one
-- per line) of to_jsonb(row)::text in primary-key order. Memory grows by 65 bytes a row, not by the row size.
CREATE FUNCTION tfai_bk.table_digest(p_tbl text, p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
SET IntervalStyle = 'postgres'
AS $f$
DECLARE v_order text; v_where text := ''; v_n bigint; v_h text;
BEGIN
  PERFORM tfai_bk.pk_columns(p_tbl);  -- E-BK-NO-PK
  v_order := tfai_bk.pk_order(p_tbl, 't');
  IF p_company IS NOT NULL THEN
    v_where := CASE WHEN p_tbl = 'tfai_company' THEN 'WHERE t.id = $1' ELSE 'WHERE t.company_id = $1' END;
  END IF;
  EXECUTE format('SELECT count(*), encode(sha256(convert_to(coalesce(string_agg(encode(sha256(convert_to(to_jsonb(t)::text, '
                 '''UTF8'')), ''hex''), chr(10) ORDER BY %s), ''''), ''UTF8'')), ''hex'') FROM public.%I t %s',
                 v_order, p_tbl, v_where)
    INTO v_n, v_h USING p_company;
  RETURN jsonb_build_object('rows', v_n, 'sha256', v_h);
END
$f$;

-- FU-33 step 2 (OPS-015): the company-scoped tables of the release catalogue (every table with a company column under row
-- level security, and the company row itself), with the company's row count and content hash for each. The test is
-- relrowsecurity, not relforcerowsecurity: the restore transaction (wp09a_restore.sql) computes the same digest while
-- FORCE is off for the load (BDR §10); every such table is also forced in the release (restore_report checks it).
CREATE FUNCTION tfai_bk.company_digest(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_tables jsonb := '{}'::jsonb; r record; v_d jsonb; v_lines text := '';
BEGIN
  IF p_company IS NULL THEN RAISE EXCEPTION 'E-BK-COMPANY: a company id is required'; END IF;
  FOR r IN SELECT c.relname::text AS tbl, coalesce(k.class, 'UNCLASSIFIED') AS class
             FROM pg_class c LEFT JOIN tfai_bk.table_class k ON k.tbl = c.relname::text
            WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
              AND (c.relname = 'tfai_company'
                   OR (c.relrowsecurity AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid
                                                            AND a.attname = 'company_id' AND NOT a.attisdropped)))
            ORDER BY c.relname::text COLLATE "C" LOOP
    v_d := tfai_bk.table_digest(r.tbl, p_company) || jsonb_build_object('class', r.class);
    v_tables := v_tables || jsonb_build_object(r.tbl, v_d);
    v_lines := v_lines || r.tbl || ' ' || (v_d ->> 'rows') || ' ' || (v_d ->> 'sha256') || chr(10);
  END LOOP;
  RETURN jsonb_build_object('company_id', p_company, 'tables', v_tables,
                            'digest_sha256', encode(sha256(convert_to(v_lines, 'UTF8')), 'hex'));
END
$f$;

-- The data digest of everything a set exports (BUSINESS_HISTORY and REINIT tables): the nightly skip rule compares it
-- with the newest complete set's, so a night without any change writes no set (BDR §4).
CREATE FUNCTION tfai_bk.data_digest() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_tables jsonb := '{}'::jsonb; r record; v_d jsonb; v_lines text := '';
BEGIN
  FOR r IN SELECT k.tbl FROM tfai_bk.table_class k JOIN pg_class c ON c.relname::text = k.tbl
             AND c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
            WHERE k.class IN ('BUSINESS_HISTORY', 'REINIT') ORDER BY k.tbl COLLATE "C" LOOP
    v_d := tfai_bk.table_digest(r.tbl, NULL);
    v_tables := v_tables || jsonb_build_object(r.tbl, v_d);
    v_lines := v_lines || r.tbl || ' ' || (v_d ->> 'rows') || ' ' || (v_d ->> 'sha256') || chr(10);
  END LOOP;
  RETURN jsonb_build_object('tables', v_tables, 'data_sha256', encode(sha256(convert_to(v_lines, 'UTF8')), 'hex'));
END
$f$;

-- Begin's snapshot check (see begin): every exported table is locked (ACCESS SHARE, which also applies any pending
-- catalog invalidations); its storage file and its column list as the relation cache has them now must equal what
-- this transaction's snapshot sees in pg_class and pg_attribute. A difference means a rewrite, TRUNCATE or column
-- change committed after the snapshot: E-BK-SNAPSHOT-STALE.
CREATE FUNCTION tfai_bk.snapshot_check() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE r record; v_now text[]; v_snap text[]; v_bad text[] := '{}';
BEGIN
  FOR r IN SELECT k.tbl, c.oid, c.relfilenode FROM tfai_bk.table_class k
             JOIN pg_class c ON c.relname::text = k.tbl AND c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
            WHERE k.class IN ('BUSINESS_HISTORY', 'REINIT') ORDER BY k.tbl COLLATE "C" LOOP
    EXECUTE format('LOCK TABLE public.%I IN ACCESS SHARE MODE', r.tbl);
    EXECUTE format('SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(to_jsonb('
                   'jsonb_populate_record(NULL::public.%I, ''{}''::jsonb))) k', r.tbl) INTO v_now;
    SELECT array_agg(a.attname::text ORDER BY a.attname::text COLLATE "C") INTO v_snap FROM pg_attribute a
     WHERE a.attrelid = r.oid AND a.attnum > 0 AND NOT a.attisdropped;
    IF r.relfilenode IS DISTINCT FROM pg_relation_filenode(r.oid) OR v_now IS DISTINCT FROM v_snap THEN
      v_bad := v_bad || r.tbl;
    END IF;
  END LOOP;
  IF cardinality(v_bad) > 0 THEN
    RAISE EXCEPTION 'E-BK-SNAPSHOT-STALE: % changed after this transaction''s snapshot; retry', array_to_string(v_bad, ', ');
  END IF;
END
$f$;

-- Catalog fingerprint of the release schema (BDR §11 step 8): restore compares it on the fresh target with the
-- manifest. Object identities and definitions only, never oids, sizes or data.
CREATE FUNCTION tfai_bk.schema_fingerprint() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v jsonb := '{}'::jsonb; v_part text; v_all text := ''; k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['columns', 'constraints', 'indexes', 'triggers', 'policies', 'functions', 'tables'] LOOP
    v_part := CASE k
      WHEN 'tables' THEN (
        SELECT string_agg(format('%s.%s %s %s %s %s', n.nspname, c.relname, c.relkind, c.relrowsecurity,
                                 c.relforcerowsecurity, pg_get_userbyid(c.relowner)), chr(10) ORDER BY n.nspname, c.relname)
          FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname IN ('public', 'tfai_bk') AND c.relkind IN ('r', 'p', 'v', 'm', 'S'))
      WHEN 'columns' THEN (
        SELECT string_agg(format('%s.%s.%s %s %s %s', n.nspname, c.relname, a.attname, format_type(a.atttypid, a.atttypmod),
                                 a.attnotnull, coalesce(pg_get_expr(d.adbin, d.adrelid), '')), chr(10)
                          ORDER BY n.nspname, c.relname, a.attnum)
          FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace
          LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
         WHERE n.nspname IN ('public', 'tfai_bk') AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped)
      WHEN 'constraints' THEN (
        SELECT string_agg(format('%s.%s %s %s', n.nspname, c.relname, k2.conname, pg_get_constraintdef(k2.oid)), chr(10)
                          ORDER BY n.nspname, c.relname, k2.conname)
          FROM pg_constraint k2 JOIN pg_class c ON c.oid = k2.conrelid JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname IN ('public', 'tfai_bk'))
      WHEN 'indexes' THEN (
        SELECT string_agg(x, chr(10) ORDER BY x COLLATE "C") FROM (
          SELECT pg_get_indexdef(i.indexrelid) AS x
            FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname IN ('public', 'tfai_bk')) q)
      WHEN 'triggers' THEN (
        SELECT string_agg(x, chr(10) ORDER BY x COLLATE "C") FROM (
          SELECT format('%s %s', pg_get_triggerdef(t.oid), t.tgenabled) AS x
            FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname IN ('public', 'tfai_bk') AND NOT t.tgisinternal) q)
      WHEN 'policies' THEN (
        SELECT string_agg(x, chr(10) ORDER BY x COLLATE "C") FROM (
          SELECT format('%s.%s %s %s %s %s %s', p.schemaname, p.tablename, p.policyname, p.cmd, p.roles::text,
                        coalesce(p.qual, ''), coalesce(p.with_check, '')) AS x
            FROM pg_policies p WHERE p.schemaname IN ('public', 'tfai_bk')) q)
      WHEN 'functions' THEN (
        SELECT string_agg(x, chr(10) ORDER BY x COLLATE "C") FROM (
          SELECT format('%s.%s(%s) %s %s %s %s %s', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid),
                        pg_get_userbyid(p.proowner), p.prosecdef, coalesce(p.proconfig::text, ''),
                        md5(coalesce(p.prosrc, '')), coalesce(p.proacl::text, '')) AS x
            FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname IN ('public', 'tfai_bk')) q)
    END;
    v := v || jsonb_build_object(k, encode(sha256(convert_to(coalesce(v_part, ''), 'UTF8')), 'hex'));
  END LOOP;
  FOR k IN SELECT x FROM jsonb_object_keys(v) x ORDER BY 1 LOOP
    v_all := v_all || k || ' ' || (v ->> k) || chr(10);
  END LOOP;
  RETURN jsonb_build_object('schema_sha256', encode(sha256(convert_to(v_all, 'UTF8')), 'hex'), 'parts', v,
                            'extensions', (SELECT jsonb_object_agg(extname, extversion) FROM pg_extension));
END
$f$;

-- Materialize one encrypted set under the caller's REPEATABLE READ snapshot (BDR §4 step 5). Internal: begin is its
-- only caller in WP-09a part 1; the FU-33 reset of part 2 calls it under the same snapshot as its company digest.
CREATE FUNCTION tfai_bk.materialize(p_agent uuid, p_batch integer, p_digest jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
SET IntervalStyle = 'postgres'
AS $f$
DECLARE
  v_set uuid := gen_random_uuid(); v_key bytea; v_fpr text; v_kid text; v_tbl text; v_class text; v_pk text[];
  v_cols text; v_tcols text; v_after jsonb; v_plain text; v_n integer; v_last jsonb; v_no integer; v_cipher bytea;
  v_tables jsonb := '{}'::jsonb; v_parts jsonb; v_rows bigint; v_seq jsonb := '{}'::jsonb; s record; v_lv bigint;
  v_ic boolean; v_bytes bigint := 0; v_nparts integer := 0; v_excl jsonb; v_inst record; v_audit bigint; v_head integer;
  v_psha text; v_csha text; v_deploy jsonb;
BEGIN
  SELECT tfai_crypto.dearmor(armored), fingerprint, key_id INTO v_key, v_fpr, v_kid FROM tfai_bk.backup_key WHERE active;
  IF v_key IS NULL THEN RAISE EXCEPTION 'E-BK-NO-KEY: no backup public key is registered (Operator: tfai_bk key-register)'; END IF;
  SELECT * INTO v_inst FROM public.tfai_instance WHERE id = 1;
  v_head := v_inst.schema_head;
  SELECT max(id) INTO v_audit FROM public.tfai_audit_event;
  SELECT to_jsonb(d) - 'id' INTO v_deploy FROM public.tfai_deployment d ORDER BY d.id DESC LIMIT 1;
  -- the set row first (state MATERIALIZED) so the parts can reference it; the manifest is filled in last
  INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, key_fingerprint, schema_head,
                                  data_sha256, last_audit_id, manifest, cipher_bytes)
  VALUES (v_set, p_agent, 'MATERIALIZED', now(), pg_current_snapshot()::text, v_fpr, v_head,
          p_digest ->> 'data_sha256', v_audit, '{}'::jsonb, 0);
  SELECT coalesce(jsonb_object_agg(tbl, class), '{}'::jsonb) INTO v_excl
    FROM tfai_bk.table_class WHERE class NOT IN ('BUSINESS_HISTORY', 'REINIT');
  FOR v_tbl, v_class IN SELECT k.tbl, k.class FROM tfai_bk.table_class k
                         WHERE k.class IN ('BUSINESS_HISTORY', 'REINIT') ORDER BY k.tbl COLLATE "C" LOOP
    v_pk := tfai_bk.pk_columns(v_tbl);
    v_tcols := tfai_bk.pk_order(v_tbl, 't');
    v_cols := tfai_bk.pk_order(v_tbl, 'x');
    v_after := NULL; v_no := 0; v_parts := '[]'::jsonb; v_rows := 0;
    LOOP
      EXECUTE format('WITH b AS (SELECT to_jsonb(t) j, row_number() OVER (ORDER BY %s) rn FROM public.%I t %s ORDER BY %s LIMIT %s) '
                     'SELECT string_agg(j::text || chr(10), '''' ORDER BY rn), count(*)::int, '
                     '(SELECT j FROM b ORDER BY rn DESC LIMIT 1) FROM b',
                     v_tcols, v_tbl,
                     CASE WHEN v_after IS NULL THEN ''
                          ELSE format('WHERE (%s) > (SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1) x)', v_tcols, v_cols, v_tbl) END,
                     v_tcols, p_batch)
        INTO v_plain, v_n, v_last USING v_after;
      EXIT WHEN v_n = 0;
      v_cipher := tfai_crypto.pgp_pub_encrypt_bytea(convert_to(v_plain, 'UTF8'), v_key);
      v_psha := encode(sha256(convert_to(v_plain, 'UTF8')), 'hex');
      v_csha := encode(sha256(v_cipher), 'hex');
      INSERT INTO tfai_bk.backup_part VALUES (v_set, v_tbl, v_no, v_n, v_psha, v_csha, v_cipher);
      v_parts := v_parts || jsonb_build_object('file', format('%s.%s.%s.pgp', v_set, v_tbl, lpad(v_no::text, 5, '0')),
                                               'part_no', v_no, 'rows', v_n, 'plain_sha256', v_psha,
                                               'cipher_sha256', v_csha, 'cipher_bytes', length(v_cipher));
      v_bytes := v_bytes + length(v_cipher); v_rows := v_rows + v_n; v_no := v_no + 1; v_nparts := v_nparts + 1;
      v_after := v_last;
      EXIT WHEN v_n < p_batch;
    END LOOP;
    v_tables := v_tables || jsonb_build_object(v_tbl, jsonb_build_object('class', v_class, 'rows', v_rows,
                                                                         'primary_key', to_jsonb(v_pk), 'parts', v_parts));
  END LOOP;
  -- sequences after the table reads: high-water marks
  FOR s IN SELECT sequencename::text AS n, increment_by FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1 LOOP
    EXECUTE format('SELECT last_value, is_called FROM public.%I', s.n) INTO v_lv, v_ic;
    v_seq := v_seq || jsonb_build_object(s.n, jsonb_build_object('last_value', v_lv, 'is_called', v_ic,
                                                                 'increment_by', s.increment_by));
  END LOOP;
  UPDATE tfai_bk.backup_set SET cipher_bytes = v_bytes, manifest = jsonb_build_object(
           'format', 'TFAI-BACKUP-3', 'format_version', 1, 'set_id', v_set, 'created_at', now(),
           'snapshot', pg_current_snapshot()::text, 'key_fingerprint', v_fpr, 'key_id', v_kid, 'batch_rows', p_batch,
           'instance', jsonb_build_object('instance_uid', v_inst.instance_uid, 'instance_epoch', v_inst.instance_epoch,
                                          'deploy_epoch', v_inst.deploy_epoch, 'data_class', v_inst.data_class,
                                          'mode', v_inst.mode),
           'schema_head', v_head, 'schema', tfai_bk.schema_fingerprint(),
           'migrations', (SELECT jsonb_agg(app || '.' || name ORDER BY app, name) FROM public.django_migrations),
           'deployment', v_deploy, 'last_audit_id', v_audit, 'data_sha256', p_digest ->> 'data_sha256',
           'tables', v_tables, 'sequences', v_seq, 'excluded_tables', v_excl,
           'part_count', v_nparts, 'cipher_bytes', v_bytes)
   WHERE set_id = v_set;
  INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
  VALUES (p_agent, 'MATERIALIZED', v_set, jsonb_build_object('parts', v_nparts, 'cipher_bytes', v_bytes));
  RETURN jsonb_build_object('outcome', 'MATERIALIZED', 'set_id', v_set, 'parts', v_nparts, 'cipher_bytes', v_bytes);
END
$f$;

-- K4 → K2 → K3: start the night's set (BDR §4 step 5). The caller's transaction must be REPEATABLE READ.
CREATE FUNCTION tfai_bk.begin(p_agent uuid, p_batch integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE
  v_open uuid; v_check jsonb; v_limit bigint; v_head integer; v_db bigint; v_est bigint; v_digest jsonb; v_prev record;
  v_fpr text; v_schema integer; v_res jsonb;
BEGIN
  IF current_setting('transaction_isolation') <> 'repeatable read' THEN RAISE EXCEPTION 'E-BK-ISOLATION'; END IF;
  IF p_batch IS NULL OR p_batch < 1 OR p_batch > 10000 THEN RAISE EXCEPTION 'E-BK-LIMIT: batch rows 1 to 10000'; END IF;
  -- R0 fence in SHARED mode first (global lock order backup, bk_agent, bk_run: docs/design/TFAI_Lock_Order.json):
  -- waits for maintenance, a migration or a restore (exclusive), never blocks business writers (shared)
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  PERFORM tfai_bk.agent_ok(p_agent);
  IF NOT pg_try_advisory_xact_lock(hashtextextended('tfai-bk-run', 0)) THEN RAISE EXCEPTION 'E-BK-BUSY'; END IF;
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED', 'UPLOADING');
  IF FOUND THEN RAISE EXCEPTION 'E-BK-OPEN-SET: %', v_open; END IF;
  -- steps 3 and 4 come first: a COMPLETE set is re-verified in Drive and released before anything else, also on a
  -- night that will skip, so Neon holds the staged copy only until the next run
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state = 'COMPLETE';
  IF FOUND THEN RAISE EXCEPTION 'E-BK-RELEASE-FIRST: %', v_open; END IF;
  v_check := tfai_bk.class_check();
  IF jsonb_array_length(v_check -> 'missing') > 0 OR jsonb_array_length(v_check -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v_check;
  END IF;
  SELECT fingerprint INTO v_fpr FROM tfai_bk.backup_key WHERE active;
  IF v_fpr IS NULL THEN RAISE EXCEPTION 'E-BK-NO-KEY: no backup public key is registered (Operator: tfai_bk key-register)'; END IF;
  -- The snapshot of this REPEATABLE READ transaction was taken when its first statement began, before the fence was
  -- granted. A schema change committed in between would be read through the new table definitions with the old
  -- snapshot (a table rewrite reads as empty: PostgreSQL "MVCC caveats"), so the night is refused and K4 retries.
  PERFORM tfai_bk.snapshot_check();
  -- skip rule: nothing exported changed since the newest complete set, under the same key and schema
  v_digest := tfai_bk.data_digest();
  SELECT schema_head INTO v_schema FROM public.tfai_instance WHERE id = 1;
  SELECT set_id, data_sha256, key_fingerprint, schema_head INTO v_prev FROM tfai_bk.backup_set
   WHERE state IN ('COMPLETE', 'RELEASED') ORDER BY created_at DESC LIMIT 1;
  IF FOUND AND v_prev.data_sha256 = v_digest ->> 'data_sha256' AND v_prev.key_fingerprint = v_fpr
     AND v_prev.schema_head = v_schema THEN
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
    VALUES (p_agent, 'SKIPPED_UNCHANGED', v_prev.set_id, jsonb_build_object('data_sha256', v_digest ->> 'data_sha256'));
    RETURN jsonb_build_object('outcome', 'SKIPPED_UNCHANGED', 'set_id', v_prev.set_id);
  END IF;
  -- staging left by an ABANDONED set is cleared; any other staged row is an inconsistency
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_part p JOIN tfai_bk.backup_set s USING (set_id) WHERE s.state <> 'ABANDONED') THEN
    RAISE EXCEPTION 'E-BK-STAGING-NOT-EMPTY';
  END IF;
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_part) THEN
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, detail)
    SELECT p_agent, 'STAGING_CLEARED', jsonb_build_object('abandoned_sets', jsonb_agg(DISTINCT set_id)) FROM tfai_bk.backup_part;
    TRUNCATE tfai_bk.backup_part;
  END IF;
  -- capacity before materializing: database size now + estimate of one set must stay under the headroom
  SELECT storage_limit_bytes, headroom_pct INTO v_limit, v_head FROM tfai_bk.config WHERE id = 1;
  v_db := pg_database_size(current_database());
  SELECT coalesce(sum(pg_relation_size(c.oid)), 0) INTO v_est FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r';
  IF v_db + v_est > v_limit * v_head / 100 THEN
    RAISE EXCEPTION 'E-BK-CAPACITY: database % bytes + set estimate % bytes > % %% of % bytes; newest complete set %',
      v_db, v_est, v_head, v_limit,
      coalesce((SELECT max(completed_at)::text FROM tfai_bk.backup_set WHERE state IN ('COMPLETE', 'RELEASED')), 'none');
  END IF;
  v_res := tfai_bk.materialize(p_agent, p_batch, v_digest);
  RETURN v_res || jsonb_build_object('db_bytes_before', v_db, 'estimate_bytes', v_est);
END
$f$;

-- One part's ciphertext (BDR §4 step 6). The first request moves the set to UPLOADING.
CREATE FUNCTION tfai_bk.part(p_agent uuid, p_set uuid, p_tbl text, p_no integer) RETURNS bytea
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_c bytea; v_state text;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT state INTO v_state FROM tfai_bk.backup_set WHERE set_id = p_set AND agent_id = p_agent FOR UPDATE;
  IF v_state IS NULL OR v_state NOT IN ('MATERIALIZED', 'UPLOADING') THEN
    RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(v_state, 'NONE');
  END IF;
  IF v_state = 'MATERIALIZED' THEN
    UPDATE tfai_bk.backup_set SET state = 'UPLOADING', uploading_at = now() WHERE set_id = p_set;
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id) VALUES (p_agent, 'UPLOADING', p_set);
  END IF;
  SELECT cipher INTO v_c FROM tfai_bk.backup_part WHERE set_id = p_set AND tbl = p_tbl AND part_no = p_no;
  IF v_c IS NULL THEN RAISE EXCEPTION 'E-BK-PART-UNKNOWN'; END IF;
  RETURN v_c;
END
$f$;

-- The manifest text, exactly as K4 writes it to <set_id>.manifest.json (UTF-8, no trailing newline): complete
-- checks the reported manifest SHA-256 against these bytes.
CREATE FUNCTION tfai_bk.manifest(p_agent uuid, p_set uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT manifest INTO v FROM tfai_bk.backup_set
   WHERE set_id = p_set AND agent_id = p_agent AND state IN ('MATERIALIZED', 'UPLOADING', 'COMPLETE');
  IF v IS NULL THEN RAISE EXCEPTION 'E-BK-SET-STATE'; END IF;
  RETURN v::text;
END
$f$;

-- K4 reports the manifest SHA-256 it wrote and every part's ciphertext SHA-256 as read back from Drive (step 8).
CREATE FUNCTION tfai_bk.complete(p_agent uuid, p_set uuid, p_report jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE r record; v_expected jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT * INTO r FROM tfai_bk.backup_set WHERE set_id = p_set AND agent_id = p_agent FOR UPDATE;
  IF r.state = 'COMPLETE' THEN RETURN 'ALREADY_COMPLETE'; END IF;
  IF r.state IS NULL OR r.state NOT IN ('MATERIALIZED', 'UPLOADING') THEN
    RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(r.state, 'NONE');
  END IF;
  SELECT coalesce(jsonb_object_agg(format('%s.%s.%s.pgp', set_id, tbl, lpad(part_no::text, 5, '0')), cipher_sha256), '{}'::jsonb)
    INTO v_expected FROM tfai_bk.backup_part WHERE set_id = p_set;
  IF p_report -> 'parts' IS DISTINCT FROM v_expected
     OR (p_report ->> 'manifest_sha256') IS DISTINCT FROM encode(sha256(convert_to(r.manifest::text, 'UTF8')), 'hex') THEN
    RAISE EXCEPTION 'E-BK-REPORT-MISMATCH';
  END IF;
  UPDATE tfai_bk.backup_set SET state = 'COMPLETE', completed_at = now(), manifest_sha256 = p_report ->> 'manifest_sha256'
   WHERE set_id = p_set;
  INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id) VALUES (p_agent, 'COMPLETE', p_set);
  RETURN 'COMPLETE';
END
$f$;

-- Before the next set: K4 re-read the previous set from Drive (marker, manifest, every part) and reports it (step 4).
CREATE FUNCTION tfai_bk.release(p_agent uuid, p_set uuid, p_drive jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE r record; v_expected jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  -- any agent with backup authority may release (one Drive per installation): an agent registered again after a
  -- revocation releases the set its predecessor completed, after re-verifying it in the same folder
  SELECT * INTO r FROM tfai_bk.backup_set WHERE set_id = p_set FOR UPDATE;
  IF r.state IS DISTINCT FROM 'COMPLETE' THEN RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(r.state, 'NONE'); END IF;
  SELECT coalesce(jsonb_object_agg(format('%s.%s.%s.pgp', set_id, tbl, lpad(part_no::text, 5, '0')), cipher_sha256), '{}'::jsonb)
    INTO v_expected FROM tfai_bk.backup_part WHERE set_id = p_set;
  IF (p_drive ->> 'marker_manifest_sha256') IS DISTINCT FROM r.manifest_sha256
     OR (p_drive ->> 'manifest_sha256') IS DISTINCT FROM r.manifest_sha256
     OR p_drive -> 'parts' IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'E-BK-DRIVE-NOT-VERIFIED';
  END IF;
  -- only one set can be staged, so TRUNCATE releases exactly this set's storage at once (V-19 run 7)
  TRUNCATE tfai_bk.backup_part;
  UPDATE tfai_bk.backup_set SET state = 'RELEASED', drive_verified_at = now(), released_at = now() WHERE set_id = p_set;
  INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id) VALUES (p_agent, 'RELEASED', p_set);
  RETURN 'RELEASED';
END
$f$;

-- as their owner: no PUBLIC execute; the login gets the five entry points only (V-19 run 7 boundary)
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tfai_bk FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.begin(uuid, integer), tfai_bk.part(uuid, uuid, text, integer),
  tfai_bk.manifest(uuid, uuid), tfai_bk.complete(uuid, uuid, jsonb), tfai_bk.release(uuid, uuid, jsonb) TO tfai_backup;
-- the Operator (and the recovery tool, as the release table owner) reads the digests, the fingerprint and the check
GRANT EXECUTE ON FUNCTION tfai_bk.company_digest(uuid), tfai_bk.data_digest(), tfai_bk.schema_fingerprint(),
  tfai_bk.class_check() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- Operator functions (tfai_migrator)
-- Revocation waits for a running backup call (exclusive agent lock) and abandons the agent's open sets (BDR §2).
CREATE FUNCTION tfai_bk.agent_revoke(p_agent uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_sets jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-agent:' || p_agent::text, 0));
  UPDATE public.tfai_agent SET status = 'REVOKED', revoked_at = now() WHERE id = p_agent AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-AGENT-UNKNOWN: no active agent %', p_agent; END IF;
  WITH a AS (UPDATE tfai_bk.backup_set SET state = 'ABANDONED', abandoned_at = now()
              WHERE agent_id = p_agent AND state IN ('MATERIALIZED', 'UPLOADING') RETURNING set_id)
  SELECT coalesce(jsonb_agg(set_id), '[]'::jsonb) INTO v_sets FROM a;
  INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
  SELECT p_agent, 'ABANDONED', (x #>> '{}')::uuid, jsonb_build_object('reason', 'agent revoked')
    FROM jsonb_array_elements(v_sets) x;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'AGENT_REVOKED', 'agent:' || p_agent, jsonb_build_object('abandoned_sets', v_sets));
  RETURN jsonb_build_object('agent_id', p_agent, 'status', 'REVOKED', 'abandoned_sets', v_sets);
END
$f$;

-- Registers the installation's public key (BDR §8); the previous key stays listed, inactive.
CREATE FUNCTION tfai_bk.key_register(p_armored text, p_fingerprint text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_kid text; v_no integer;
BEGIN
  IF p_armored IS NULL OR p_armored NOT LIKE '-----BEGIN PGP PUBLIC KEY BLOCK-----%' THEN
    RAISE EXCEPTION 'E-BK-KEY: an ASCII-armored OpenPGP public key is required (never a private key)';
  END IF;
  BEGIN
    v_kid := upper(tfai_crypto.pgp_key_id(tfai_crypto.dearmor(p_armored)));
    -- a trial encryption: pgcrypto encrypts to RSA and Elgamal subkeys only, so an unusable key fails here, not at begin
    PERFORM tfai_crypto.pgp_pub_encrypt('tfai backup key check', tfai_crypto.dearmor(p_armored));
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'E-BK-KEY: the key cannot be used for encryption: %', SQLERRM;
  END;
  IF v_kid IS NULL OR v_kid !~ '^[0-9A-F]{16}$' THEN RAISE EXCEPTION 'E-BK-KEY: no encryption key id (%)', v_kid; END IF;
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_key WHERE fingerprint = upper(p_fingerprint) AND active) THEN
    RETURN jsonb_build_object('fingerprint', upper(p_fingerprint), 'key_id', v_kid, 'outcome', 'ALREADY_ACTIVE');
  END IF;
  UPDATE tfai_bk.backup_key SET active = false WHERE active;
  INSERT INTO tfai_bk.backup_key (fingerprint, key_id, armored) VALUES (upper(p_fingerprint), v_kid, p_armored)
  RETURNING key_no INTO v_no;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'BACKUP_KEY_REGISTERED', 'backup-key:' || upper(p_fingerprint),
          jsonb_build_object('key_no', v_no, 'key_id', v_kid));
  RETURN jsonb_build_object('fingerprint', upper(p_fingerprint), 'key_id', v_kid, 'key_no', v_no, 'outcome', 'REGISTERED');
END
$f$;

REVOKE ALL ON FUNCTION tfai_bk.agent_revoke(uuid), tfai_bk.key_register(text, text) FROM PUBLIC;

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 7
-- New schema (tfai_bk, tfai_crypto, tfai_agent): a Worker build is tested against head 7 (wrangler.toml).
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 7;
UPDATE public.tfai_instance SET schema_head = 7;
