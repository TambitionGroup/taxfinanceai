# shellcheck shell=bash
# C-04 (FSD 0.3 FC-10.11; QA-S01-003): destructive test-harness steps act only on
# a database named tfai_test_* in a cluster that carries the disposable marker.
# Both are checked before any DROP/CREATE/ALTER. No flag can disable the checks.
# Source this file; call tfai_require_disposable DBNAME. Needs TFAI_PG_SUPER_URL.
TFAI_DISPOSABLE_MARKER="TFAI_DISPOSABLE_TEST_CLUSTER"

tfai_require_disposable() {
  local db="${1:-}" mark
  if ! [[ "$db" =~ ^tfai_test_[a-z0-9_]{1,40}$ ]]; then
    echo "E-HARNESS-NAME: refusing database '$db': destructive harness steps require a name matching tfai_test_[a-z0-9_]{1,40}" >&2
    exit 3
  fi
  mark="$(psql "${TFAI_PG_SUPER_URL:?}" -XAtq -v ON_ERROR_STOP=1 \
    -c "SELECT coalesce(shobj_description(oid, 'pg_database'), '') FROM pg_database WHERE datname = 'postgres'")" || {
    echo "E-HARNESS-MARKER: cannot read the cluster marker" >&2; exit 3; }
  if [ "$mark" != "$TFAI_DISPOSABLE_MARKER" ]; then
    echo "E-HARNESS-MARKER: cluster is not marked disposable (COMMENT ON DATABASE postgres); see ops/mark_disposable_cluster.sh" >&2
    exit 3
  fi
}
