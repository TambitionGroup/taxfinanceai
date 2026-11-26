#!/usr/bin/env bash
# Reset the disposable test cluster, install from scratch, migrate, run the suite.
# C-04: acts only on a tfai_test_* database in a cluster carrying the disposable
# marker (checked first; no flag can disable the checks). Required env: TFAI_PG_SUPER_URL.
# Optional: TFAI_DB_HOST/PORT (default 127.0.0.1/5432), TFAI_DB_NAME (default tfai_test_main).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}"
export TFAI_DB_HOST="${TFAI_DB_HOST:-127.0.0.1}" TFAI_DB_PORT="${TFAI_DB_PORT:-5432}" TFAI_DB_NAME="${TFAI_DB_NAME:-tfai_test_main}"
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
tfai_require_disposable "$TFAI_DB_NAME"
PY="${TFAI_PYTHON:-.venv/bin/python}"
rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
ops/test_cluster_reset.sh "$TFAI_DB_NAME"
export TFAI_OPERATOR_DB_PASSWORD="$(rnd)" TFAI_DB_PASSWORD="$(rnd)" TFAI_SECRET_KEY="$(rnd)"
ops/install_local.sh
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
exec "$PY" -m pytest "$@"
