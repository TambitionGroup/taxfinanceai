-- TaxFinanceAI: cluster roles and database (run once by a PostgreSQL superuser).
-- Usage:
--   psql "$TFAI_PG_SUPER_URL" -v ON_ERROR_STOP=1 \
--        -v dbname=tfai -v migrator_password=... -v app_password=... \
--        -f ops/db/00_roles.sql
-- Roles are created if absent; their attributes are (re)asserted every run.
-- The database :dbname must not already exist (fresh install).

SELECT 'CREATE ROLE tfai_migrator LOGIN'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_migrator') \gexec
SELECT 'CREATE ROLE tfai_app LOGIN'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_app') \gexec
SELECT 'CREATE ROLE tfai_svc NOLOGIN'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tfai_svc') \gexec

ALTER ROLE tfai_migrator LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'migrator_password';
ALTER ROLE tfai_app      LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'app_password';
ALTER ROLE tfai_svc    NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

-- The migrator may SET ROLE tfai_svc only to assign function ownership; it
-- does not inherit tfai_svc privileges. (PostgreSQL 16+ grant options.)
GRANT tfai_svc TO tfai_migrator WITH INHERIT FALSE, SET TRUE;

CREATE DATABASE :"dbname" OWNER tfai_migrator ENCODING 'UTF8' TEMPLATE template0;
REVOKE ALL ON DATABASE :"dbname" FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE :"dbname" TO tfai_app;

\connect :"dbname"
-- Trusted search_path: nobody but the owner may create objects in public.
ALTER SCHEMA public OWNER TO tfai_migrator;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tfai_app, tfai_svc;
