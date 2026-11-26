#!/usr/bin/env bash
# One-time, deliberate step: mark a dedicated PostgreSQL cluster as disposable for
# the TaxFinanceAI test harness (C-04). Refuses a cluster that holds any database
# other than postgres, template0/1 and tfai_test_*. Required env: TFAI_PG_SUPER_URL.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}"
others="$(psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c \
  "SELECT string_agg(datname, ', ') FROM pg_database WHERE datname NOT IN ('postgres', 'template0', 'template1') AND datname !~ '^tfai_test_'")"
if [ -n "$others" ]; then
  echo "E-HARNESS-MARKER: refusing to mark a cluster that holds other databases: $others" >&2; exit 3
fi
psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c "COMMENT ON DATABASE postgres IS 'TFAI_DISPOSABLE_TEST_CLUSTER'"
echo "MARKED_DISPOSABLE"
