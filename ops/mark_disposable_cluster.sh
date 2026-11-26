#!/usr/bin/env bash
# One-time, deliberate step: mark a DEDICATED PostgreSQL cluster as disposable for
# the TaxFinanceAI test harness (C-04, S01R-04). The marker is bound to this
# cluster's system identifier, so a copied marker or a different endpoint is refused.
# Refuses a cluster holding any database other than postgres/template0/template1/tfai_test_*
# or any role other than the bootstrap superuser, pg_* roles and tfai_* roles.
# Required env: TFAI_PG_SUPER_URL, TFAI_DB_HOST, TFAI_DB_PORT (same endpoint).
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
: "${TFAI_PG_SUPER_URL:?}"
others="$(_tfai_q "SELECT string_agg(datname, ', ') FROM pg_database WHERE datname NOT IN ('postgres', 'template0', 'template1') AND datname !~ '$TFAI_TEST_DB_RE'")"
[ -z "$others" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: refusing to mark a cluster that holds other databases: $others"
others="$(_tfai_q "SELECT string_agg(rolname, ', ') FROM pg_roles WHERE oid <> 10 AND rolname !~ '^pg_' AND rolname !~ '^tfai_'")"
[ -z "$others" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: refusing to mark a cluster that holds other roles: $others"
mark="$(tfai_cluster_marker)"
_tfai_q "COMMENT ON DATABASE postgres IS '$mark'"
tfai_require_disposable tfai_test_main   # validates endpoint, marker and inventory as the harness will
echo "MARKED_DISPOSABLE $mark"
