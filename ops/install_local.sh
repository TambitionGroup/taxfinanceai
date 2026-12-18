#!/usr/bin/env bash
# Fresh local install against an existing PostgreSQL 17 server (synthetic data only).
# One persistent database per installation (TFAI_DB_NAME): the ORDINARY and CPA profiles of OPS-010
# (docs/runbook/TFAI_Installation_Guide.md); the maintainer's QA environment is a separate project (OPS-006).
# Required env: TFAI_PG_SUPER_URL (superuser URL, used only for role/database creation),
#   TFAI_DB_HOST, TFAI_DB_PORT, TFAI_DB_NAME, TFAI_OPERATOR_DB_PASSWORD, TFAI_DB_PASSWORD, TFAI_SECRET_KEY,
#   TFAI_BACKUP_DB_PASSWORD (the tfai_backup login of WP-09a, ops/db/10_backup_roles.sql; left unchanged when the
#   role exists already).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}" "${TFAI_DB_NAME:?}" "${TFAI_OPERATOR_DB_PASSWORD:?}" "${TFAI_DB_PASSWORD:?}" "${TFAI_SECRET_KEY:?}"
: "${TFAI_BACKUP_DB_PASSWORD:?}"
PY="${TFAI_PYTHON:-.venv/bin/python}"
# The role passwords never go on a command line, where every local user can read them (ps, /proc/<pid>/cmdline):
# psql takes them from its environment (\getenv), and the script it runs comes on its standard input.
psql "$TFAI_PG_SUPER_URL" -X -q -v ON_ERROR_STOP=1 -v dbname="$TFAI_DB_NAME" <<'SQL'
\getenv migrator_password TFAI_OPERATOR_DB_PASSWORD
\getenv app_password TFAI_DB_PASSWORD
\i ops/db/00_roles.sql
SQL
psql "$TFAI_PG_SUPER_URL" -X -q -v ON_ERROR_STOP=1 >/dev/null <<'SQL'
\getenv backup_password TFAI_BACKUP_DB_PASSWORD
\i ops/db/10_backup_roles.sql
SQL
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
"$PY" manage.py check --fail-level WARNING
"$PY" manage.py migrate --database operator --noinput
echo "INSTALL_OK db=$TFAI_DB_NAME"
