#!/usr/bin/env bash
# Reset the disposable test cluster to a pre-install state (C-04): drop every
# tfai_test_* database and the three product roles. Guarded by marker AND name.
# DROP ROLE fails (and nothing further happens) if a role still has objects or
# privileges outside tfai_test_* databases. Usage: test_cluster_reset.sh DBNAME
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
tfai_require_disposable "${1:-}"
for db in $(psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c "SELECT datname FROM pg_database WHERE datname ~ '^tfai_test_[a-z0-9_]{1,40}$'"); do
  psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c "DROP DATABASE \"$db\" WITH (FORCE)"
done
psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c "DROP ROLE IF EXISTS tfai_app" -c "DROP ROLE IF EXISTS tfai_migrator" -c "DROP ROLE IF EXISTS tfai_svc"
echo "TEST_CLUSTER_RESET"
