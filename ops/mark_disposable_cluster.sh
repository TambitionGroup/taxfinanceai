#!/usr/bin/env bash
# One-time, deliberate step: mark a DEDICATED PostgreSQL cluster as disposable for the
# TaxFinanceAI test harness (C-04, S01R-04/-R). Runs the same target checks as the harness
# (strict URL, no libpq overrides, same cluster through both endpoints), takes the harness
# lock, refuses foreign databases, roles or dependencies, then writes the marker bound to this
# cluster's system identifier and re-validates it.
# Required env: TFAI_PG_SUPER_URL (…/postgres), TFAI_DB_HOST, TFAI_DB_PORT.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
: "${TFAI_PG_SUPER_URL:?}"
tfai_check_target tfai_test_main
coproc TFAI_HARNESS_LOCK_PROC { PGAPPNAME=tfai-test-harness psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 2>&1; }
echo "SELECT pg_backend_pid() || '|' || pg_try_advisory_lock($TFAI_HARNESS_LOCK_KEY)::text;" >&"${TFAI_HARNESS_LOCK_PROC[1]}"
got=""; read -r -t 20 got <&"${TFAI_HARNESS_LOCK_PROC[0]}" || true
[ "${got#*|}" = "true" ] || _tfai_harness_fail "E-HARNESS-BUSY: another harness run holds this cluster"
TFAI_HARNESS_LOCK_PID="${got%%|*}"
tfai_check_inventory
mark="$(tfai_cluster_marker)"
_tfai_q "COMMENT ON DATABASE postgres IS '$mark'"
TFAI_DB_NAME=tfai_test_main tfai_preflight   # validates lock, endpoint, marker and inventory as the harness will
echo "MARKED_DISPOSABLE $mark"
