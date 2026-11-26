#!/usr/bin/env bash
# Recreate the test database from scratch, migrate, and run the full suite on PostgreSQL.
# Required env: TFAI_PG_SUPER_URL. Optional: TFAI_DB_HOST/PORT (default 127.0.0.1/5432).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}"
export TFAI_DB_HOST="${TFAI_DB_HOST:-127.0.0.1}" TFAI_DB_PORT="${TFAI_DB_PORT:-5432}" TFAI_DB_NAME="${TFAI_DB_NAME:-tfai_test}"
PY="${TFAI_PYTHON:-.venv/bin/python}"
rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
export TFAI_OPERATOR_DB_PASSWORD="$(rnd)" TFAI_DB_PASSWORD="$(rnd)" TFAI_SECRET_KEY="$(rnd)"
psql "$TFAI_PG_SUPER_URL" -X -q -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS \"$TFAI_DB_NAME\" WITH (FORCE)"
ops/install_local.sh
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
exec "$PY" -m pytest "$@"
