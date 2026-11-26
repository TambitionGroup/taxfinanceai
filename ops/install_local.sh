#!/usr/bin/env bash
# Fresh local install against an existing PostgreSQL 17 server (synthetic data only).
# Required env: TFAI_PG_SUPER_URL (superuser URL, used only for role/database creation),
#   TFAI_DB_HOST, TFAI_DB_PORT, TFAI_DB_NAME, TFAI_OPERATOR_DB_PASSWORD, TFAI_DB_PASSWORD, TFAI_SECRET_KEY.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}" "${TFAI_DB_NAME:?}" "${TFAI_OPERATOR_DB_PASSWORD:?}" "${TFAI_DB_PASSWORD:?}" "${TFAI_SECRET_KEY:?}"
PY="${TFAI_PYTHON:-.venv/bin/python}"
psql "$TFAI_PG_SUPER_URL" -X -q -v ON_ERROR_STOP=1 \
  -v dbname="$TFAI_DB_NAME" -v migrator_password="$TFAI_OPERATOR_DB_PASSWORD" -v app_password="$TFAI_DB_PASSWORD" \
  -f ops/db/00_roles.sql
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
"$PY" manage.py check --fail-level WARNING
"$PY" manage.py migrate --database operator --noinput
# S02R-04: protected blob store outside every web root (the runtime guard refuses to start without it).
BLOB_ROOT="${TFAI_BLOB_ROOT:-var/blobs}"
mkdir -p "$BLOB_ROOT" && chmod 750 "$BLOB_ROOT"
echo "INSTALL_OK db=$TFAI_DB_NAME blob_root=$BLOB_ROOT"
