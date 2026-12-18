-- TaxFinanceAI: cluster roles and database (run once by a PostgreSQL superuser).
-- Usage, with the two passwords in the environment variables TFAI_OPERATOR_DB_PASSWORD and TFAI_DB_PASSWORD,
-- never on a command line (ops/install_local.sh runs it this way; R0's install script used -v variables):
--   printf '%s\n' '\getenv migrator_password TFAI_OPERATOR_DB_PASSWORD' '\getenv app_password TFAI_DB_PASSWORD' \
--     '\i ops/db/00_roles.sql' | psql "$TFAI_PG_SUPER_URL" -X -v ON_ERROR_STOP=1 -v dbname=tfai
--
-- C-04 (FSD 0.3 FC-10.11; QA-S01-003): this bootstrap never ALTERs an existing
-- role. Every check runs before any change:
--   * the database :dbname must not exist (fresh install only);
--   * a pre-existing tfai_migrator / tfai_app / tfai_svc is accepted only if its
--     attributes and memberships already equal the contract below
--     (E-ROLE-CONTRACT otherwise); its password is left unchanged, so the
--     caller must supply the existing password.
-- Absent roles are created with the contract attributes and the given password.
--
-- Contract:
--   tfai_migrator LOGIN    NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT
--   tfai_app      LOGIN    NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT
--   tfai_svc      NOLOGIN  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT
--   memberships: exactly tfai_svc -> tfai_migrator WITH INHERIT FALSE, SET TRUE (once both exist), and, once
--                ops/db/10_backup_roles.sql has run (WP-09a), tfai_bk_owner -> tfai_migrator with the same options;
--                tfai_app is a member of no role and has no members.

SELECT format('DO $chk$ BEGIN RAISE EXCEPTION %L; END $chk$',
              'E-DB-EXISTS: database ' || :'dbname' || ' already exists (fresh install only)')
 WHERE EXISTS (SELECT 1 FROM pg_database WHERE datname = :'dbname') \gexec

DO $chk$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(r.rolname, ', ' ORDER BY r.rolname) INTO v_bad
    FROM pg_roles r
   WHERE r.rolname IN ('tfai_migrator', 'tfai_app', 'tfai_svc')
     AND (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls OR NOT r.rolinherit
          OR r.rolcanlogin IS DISTINCT FROM (r.rolname <> 'tfai_svc'));
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: existing role(s) % differ from the contract attributes; refusing to ALTER', v_bad;
  END IF;
  SELECT string_agg(g.rolname || ' -> ' || m.rolname, ', ') INTO v_bad
    FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
   WHERE (g.rolname IN ('tfai_migrator', 'tfai_app', 'tfai_svc') OR m.rolname IN ('tfai_migrator', 'tfai_app', 'tfai_svc'))
     AND NOT (g.rolname = 'tfai_svc' AND m.rolname = 'tfai_migrator' AND NOT a.inherit_option AND a.set_option
              AND NOT a.admin_option)
     -- WP-09a: the backup owner role of ops/db/10_backup_roles.sql, held the same way (SET only, never inherited)
     AND NOT (g.rolname = 'tfai_bk_owner' AND m.rolname = 'tfai_migrator' AND NOT a.inherit_option AND a.set_option
              AND NOT a.admin_option)
     -- PostgreSQL 16+: a non-superuser installer with CREATEROLE is automatically granted ADMIN, without
     -- INHERIT or SET, on each role it creates. That grant lets it manage the role, not act as it.
     AND NOT (m.rolname = current_user AND g.rolname IN ('tfai_migrator', 'tfai_app', 'tfai_svc')
              AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option
              AND NOT (SELECT rolsuper FROM pg_roles WHERE rolname = current_user));
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: role membership(s) % differ from the contract; refusing to change them', v_bad;
  END IF;
END
$chk$;

-- All checks passed: create absent roles only.
SELECT format('CREATE ROLE tfai_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT PASSWORD %L',
              :'migrator_password')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_migrator') \gexec
SELECT format('CREATE ROLE tfai_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT PASSWORD %L',
              :'app_password')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_app') \gexec
SELECT 'CREATE ROLE tfai_svc NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_svc') \gexec

-- The migrator may SET ROLE tfai_svc only to assign function ownership; it
-- does not inherit tfai_svc privileges. (PostgreSQL 16+ grant options.)
SELECT 'GRANT tfai_svc TO tfai_migrator WITH INHERIT FALSE, SET TRUE'
 WHERE NOT EXISTS (SELECT 1 FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
                    WHERE g.rolname = 'tfai_svc' AND m.rolname = 'tfai_migrator') \gexec

-- Managed PostgreSQL (Neon and similar; B-22): the installer is not a superuser, so it may create a
-- database OWNER tfai_migrator, and change the owner of its public schema, only while it can SET ROLE
-- tfai_migrator. It takes that membership for these statements alone and gives it back below; the
-- postcondition at the end refuses to finish while it can still act as any product role.
SELECT rolsuper AS tfai_installer_is_super FROM pg_roles WHERE rolname = current_user \gset
\if :tfai_installer_is_super
\else
GRANT tfai_migrator TO CURRENT_USER WITH INHERIT FALSE, SET TRUE;
\endif
CREATE DATABASE :"dbname" OWNER tfai_migrator ENCODING 'UTF8' TEMPLATE template0;
REVOKE ALL ON DATABASE :"dbname" FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE :"dbname" TO tfai_app;

\connect :"dbname"
\if :tfai_installer_is_super
\else
SET ROLE tfai_migrator;  -- as the database owner, which owns public through pg_database_owner
\endif
-- Trusted search_path: nobody but the owner may create objects in public.
ALTER SCHEMA public OWNER TO tfai_migrator;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tfai_app, tfai_svc;
\if :tfai_installer_is_super
\else
RESET ROLE;
REVOKE tfai_migrator FROM CURRENT_USER;
\endif

-- Postcondition: the installer can neither SET ROLE to nor inherit any product role.
DO $post$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(g.rolname, ', ' ORDER BY g.rolname) INTO v_bad
    FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
   WHERE m.rolname = current_user AND g.rolname IN ('tfai_migrator', 'tfai_app', 'tfai_svc')
     AND (a.inherit_option OR a.set_option);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-ROLE-CONTRACT: the installer % can still act as %; revoke it before use', current_user, v_bad;
  END IF;
END
$post$;
