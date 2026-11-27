#!/usr/bin/env bash
# Reset the disposable test cluster, install from scratch, migrate, run the suite.
# C-04/S01R-04: acts only on a tfai_test_* database on the identity-marked, dedicated
# cluster at the same endpoint as the tests, after inventory and dependency checks,
# holding the harness lock for the whole run; no flag can disable the checks.
# Required env: TFAI_PG_SUPER_URL. Optional: TFAI_DB_HOST/PORT (default 127.0.0.1/5432),
# TFAI_DB_NAME (default tfai_test_main).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}"
export TFAI_DB_HOST="${TFAI_DB_HOST:-127.0.0.1}" TFAI_DB_PORT="${TFAI_DB_PORT:-5432}" TFAI_DB_NAME="${TFAI_DB_NAME:-tfai_test_main}"
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
tfai_require_disposable "$TFAI_DB_NAME"
tfai_harness_lock
PY="${TFAI_PYTHON:-.venv/bin/python}"
rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
tfai_reset_cluster
export TFAI_OPERATOR_DB_PASSWORD="$(rnd)" TFAI_DB_PASSWORD="$(rnd)" TFAI_SECRET_KEY="$(rnd)"
export TFAI_BLOB_ROOT="$(mktemp -d -t tfai-blobs-XXXXXX)"   # per-run blob volume (B-04), outside the tree
# The main test database registers sources as the MCP Worker's store would hold them (no file on this
# host), so its runtime start skips the blob integrity check; B-19 tests run it on isolated instances.
export TFAI_STARTUP_BLOB_CHECK=0
ops/install_local.sh
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
# DEV-06E: the MCP Worker's Node test dependencies, pinned by worker/package-lock.json (install scripts off)
if [ ! -d worker/node_modules ]; then
  npm ci --prefix worker --ignore-scripts --no-audit --no-fund >/dev/null
fi
set +e
"$PY" -m pytest "$@"   # not exec: this shell keeps the harness lock session open until pytest ends
exit $?
