-- TaxFinanceAI: the two backup roles of WP-09a (TFAI-BDR-S3-001 §2; FSD 1.0 FU-7; ISSUE-0027).
-- Run by the installer (a PostgreSQL superuser, or the managed-cluster owner role with CREATEROLE such as Neon's
-- neondb_owner) after ops/db/00_roles.sql on a fresh install, and before the migrations of this release on an
-- existing one (release/upgrade.sh step ROLES). Cluster-wide: it changes roles only, never a database; the
-- database privileges (CONNECT, schema tfai_bk, EXECUTE grants) come from migration operations 0012.
-- Usage, with the password in the environment variable TFAI_BACKUP_DB_PASSWORD, never on the command line:
--   printf '%s\n' '\getenv backup_password TFAI_BACKUP_DB_PASSWORD' '\i ops/db/10_backup_roles.sql' |
--     psql "$ADMIN_URL" -X -v ON_ERROR_STOP=1
--
-- Like 00_roles.sql (C-04) it never ALTERs an existing role. Every check runs before any change, in one
-- transaction:
--   * tfai_migrator must exist (00_roles.sql first);
--   * a pre-existing tfai_bk_owner / tfai_backup is accepted only if its attributes equal the contract below;
--     its password is left unchanged, so the caller must supply the existing password;
--   * every existing membership that involves either role must be one of the contract memberships.
-- Absent roles and absent contract memberships are created.
--
-- Contract:
--   tfai_bk_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS   INHERIT
--   tfai_backup   LOGIN   NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT
--   memberships: pg_read_all_data -> tfai_bk_owner WITH INHERIT TRUE, SET FALSE (a NOINHERIT grant cannot read on
--                  PostgreSQL 16+: V-19 runs 3 and 4);
--                tfai_bk_owner -> tfai_migrator WITH INHERIT FALSE, SET TRUE (the migration creates the backup
--                  functions as their owner, and the Operator backup reads through it: ISSUE-0027);
--                tfai_backup is a member of no role and has no members.
-- Postcondition: the installer can neither SET ROLE to nor inherit either role.
\set ON_ERROR_STOP 1
BEGIN;

DO $chk$
DECLARE v_bad text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_migrator') THEN
    RAISE EXCEPTION 'E-ROLE-ORDER: tfai_migrator does not exist; run ops/db/00_roles.sql first';
  END IF;
  SELECT string_agg(r.rolname, ', ' ORDER BY r.rolname) INTO v_bad
    FROM pg_roles r
   WHERE r.rolname IN ('tfai_bk_owner', 'tfai_backup')
     AND (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR NOT r.rolinherit
          OR r.rolbypassrls IS DISTINCT FROM (r.rolname = 'tfai_bk_owner')
          OR r.rolcanlogin IS DISTINCT FROM (r.rolname = 'tfai_backup'));
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: existing role(s) % differ from the contract attributes; refusing to ALTER', v_bad;
  END IF;
  SELECT string_agg(g.rolname || ' -> ' || m.rolname, ', ') INTO v_bad
    FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
   WHERE (g.rolname IN ('tfai_bk_owner', 'tfai_backup') OR m.rolname IN ('tfai_bk_owner', 'tfai_backup'))
     AND NOT (g.rolname = 'pg_read_all_data' AND m.rolname = 'tfai_bk_owner' AND a.inherit_option AND NOT a.set_option
              AND NOT a.admin_option)
     AND NOT (g.rolname = 'tfai_bk_owner' AND m.rolname = 'tfai_migrator' AND NOT a.inherit_option AND a.set_option
              AND NOT a.admin_option)
     -- PostgreSQL 16+: a non-superuser installer with CREATEROLE is automatically granted ADMIN, without INHERIT or
     -- SET, on each role it creates (Neon: grantor cloud_admin; evidence/r1a/wp09a/neon_qa_probe_20261216.log).
     AND NOT (m.rolname = current_user AND g.rolname IN ('tfai_bk_owner', 'tfai_backup')
              AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option
              AND NOT (SELECT rolsuper FROM pg_roles WHERE rolname = current_user));
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: role membership(s) % differ from the contract; refusing to change them', v_bad;
  END IF;
END
$chk$;

-- All checks passed: create absent roles and absent contract memberships only.
SELECT format('CREATE ROLE tfai_bk_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS INHERIT')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_bk_owner') \gexec
SELECT format('CREATE ROLE tfai_backup LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT PASSWORD %L',
              :'backup_password')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_backup') \gexec
SELECT 'GRANT pg_read_all_data TO tfai_bk_owner WITH INHERIT TRUE, SET FALSE'
 WHERE NOT EXISTS (SELECT 1 FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
                    WHERE g.rolname = 'pg_read_all_data' AND m.rolname = 'tfai_bk_owner') \gexec
SELECT 'GRANT tfai_bk_owner TO tfai_migrator WITH INHERIT FALSE, SET TRUE'
 WHERE NOT EXISTS (SELECT 1 FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
                    WHERE g.rolname = 'tfai_bk_owner' AND m.rolname = 'tfai_migrator') \gexec

-- Postcondition: the installer can neither SET ROLE to nor inherit either backup role; both contract memberships
-- exist with their options.
DO $post$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(g.rolname, ', ' ORDER BY g.rolname) INTO v_bad
    FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
   WHERE m.rolname = current_user AND g.rolname IN ('tfai_bk_owner', 'tfai_backup')
     AND (a.inherit_option OR a.set_option);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: the installer % can still act as %; revoke it before use', current_user, v_bad;
  END IF;
  IF (SELECT count(*) FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
       WHERE (g.rolname, m.rolname, a.inherit_option, a.set_option, a.admin_option) IN
             (('pg_read_all_data', 'tfai_bk_owner', true, false, false), ('tfai_bk_owner', 'tfai_migrator', false, true, false))) <> 2 THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: the backup role memberships are not as the contract requires';
  END IF;
END
$post$;
COMMIT;
\echo BACKUP_ROLES_OK
