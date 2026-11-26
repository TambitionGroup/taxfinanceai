#!/usr/bin/env bash
# Standalone reset of the disposable test cluster to a pre-install state (C-04,
# S01R-04): every tfai_test_* database and the three product roles are dropped,
# only after every guard check (ops/test_cluster_guard.sh) passed and while this
# script holds the harness lock. Usage: test_cluster_reset.sh DBNAME
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
tfai_require_disposable "${1:-}"
tfai_harness_lock
tfai_reset_cluster
