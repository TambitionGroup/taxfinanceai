#!/usr/bin/env bash
# Standalone reset of the disposable test cluster to a pre-install state (C-04, S01R-04/-R):
# every tfai_test_* database and the three product roles are dropped, only after every guard
# check (ops/test_cluster_guard.sh) passed, under the harness lock, re-validated immediately
# before the first DROP. Usage: test_cluster_reset.sh DBNAME
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
export TFAI_DB_NAME="${1:-}"
tfai_require_disposable "$TFAI_DB_NAME"
tfai_harness_lock
tfai_reset_cluster
