# shellcheck shell=bash
# Disposable test-cluster guard (C-04; REV-CHATGPT-006 S01R-04; FSD 0.3 FC-10.11).
# Destructive harness steps run only when ALL of the following hold, checked
# before any DROP/CREATE/ALTER; no flag can disable the checks:
#   E-HARNESS-NAME        target database matches tfai_test_[a-z0-9_]{1,40}
#   E-HARNESS-ENDPOINT    TFAI_PG_SUPER_URL host/port equal TFAI_DB_HOST/TFAI_DB_PORT
#                         (the cluster that is reset is the cluster that is tested)
#   E-HARNESS-MARKER      the postgres database comment equals
#                         TFAI_DISPOSABLE_TEST_CLUSTER:<system_identifier of THIS cluster>
#   E-HARNESS-INVENTORY   only postgres/template0/template1/tfai_test_* databases and only
#                         the bootstrap superuser, pg_* roles, tfai_app/tfai_migrator/tfai_svc
#                         and tfai_test_* roles exist (re-validated on every run)
#   E-HARNESS-DEPENDENCY  no product or tfai_test_* role owns or holds privileges on anything
#                         outside tfai_test_* databases (so DROP ROLE cannot fail half-way)
#   E-HARNESS-BUSY        no other harness run holds the cluster (session advisory lock,
#                         held until the calling script exits)
# Source this file. Needs TFAI_PG_SUPER_URL (superuser of the disposable cluster).
TFAI_DISPOSABLE_MARKER_PREFIX="TFAI_DISPOSABLE_TEST_CLUSTER:"
TFAI_HARNESS_LOCK_KEY=727274
TFAI_TEST_DB_RE='^tfai_test_[a-z0-9_]{1,40}$'

_tfai_harness_fail() { echo "$1" >&2; exit 3; }

_tfai_q() { psql "${TFAI_PG_SUPER_URL:?}" -XAtq -v ON_ERROR_STOP=1 -c "$1"; }

tfai_cluster_marker() { echo "${TFAI_DISPOSABLE_MARKER_PREFIX}$(_tfai_q 'SELECT system_identifier FROM pg_control_system()')"; }

tfai_require_disposable() {
  local db="${1:-}" url_host url_port mark expect bad
  [[ "$db" =~ $TFAI_TEST_DB_RE ]] || _tfai_harness_fail \
    "E-HARNESS-NAME: refusing database '$db': destructive harness steps require a name matching tfai_test_[a-z0-9_]{1,40}"
  if [[ "${TFAI_PG_SUPER_URL:-}" =~ ^postgres(ql)?://[^@/]*@([A-Za-z0-9.-]+)(:([0-9]+))?/ ]]; then
    url_host="${BASH_REMATCH[2]}"; url_port="${BASH_REMATCH[4]:-5432}"
  else
    _tfai_harness_fail "E-HARNESS-ENDPOINT: TFAI_PG_SUPER_URL must be postgresql://user:password@host:port/db"
  fi
  [ "$url_host" = "${TFAI_DB_HOST:-127.0.0.1}" ] && [ "$url_port" = "${TFAI_DB_PORT:-5432}" ] || _tfai_harness_fail \
    "E-HARNESS-ENDPOINT: superuser endpoint $url_host:$url_port differs from test endpoint ${TFAI_DB_HOST:-127.0.0.1}:${TFAI_DB_PORT:-5432}"
  mark="$(_tfai_q "SELECT coalesce(shobj_description(oid, 'pg_database'), '') FROM pg_database WHERE datname = 'postgres'")" \
    || _tfai_harness_fail "E-HARNESS-MARKER: cannot read the cluster marker"
  expect="$(tfai_cluster_marker)" || _tfai_harness_fail "E-HARNESS-MARKER: cannot read the cluster system identifier"
  [ "$mark" = "$expect" ] || _tfai_harness_fail \
    "E-HARNESS-MARKER: cluster is not marked disposable, or the marker belongs to another cluster (see ops/mark_disposable_cluster.sh)"
  bad="$(_tfai_q "SELECT string_agg(datname, ', ') FROM pg_database
                   WHERE datname NOT IN ('postgres', 'template0', 'template1') AND datname !~ '$TFAI_TEST_DB_RE'")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: cluster holds non-test database(s): $bad"
  bad="$(_tfai_q "SELECT string_agg(rolname, ', ') FROM pg_roles
                   WHERE oid <> 10 AND rolname !~ '^pg_' AND rolname NOT IN ('tfai_app', 'tfai_migrator', 'tfai_svc')
                     AND rolname !~ '^tfai_test_[a-z0-9_]+$'")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: cluster holds foreign role(s): $bad"
  bad="$(_tfai_q "SELECT string_agg(DISTINCT r.rolname || ' in ' || coalesce(d.datname, 'shared object ' || s.objid::text), ', ')
                    FROM pg_shdepend s JOIN pg_roles r ON r.oid = s.refobjid AND s.refclassid = 'pg_authid'::regclass
                    LEFT JOIN pg_database d ON d.oid = s.dbid
                   WHERE (r.rolname IN ('tfai_app', 'tfai_migrator', 'tfai_svc') OR r.rolname ~ '^tfai_test_')
                     AND NOT (s.dbid <> 0 AND d.datname ~ '$TFAI_TEST_DB_RE')
                     AND NOT (s.dbid = 0 AND s.classid = 'pg_database'::regclass
                              AND (SELECT datname FROM pg_database WHERE oid = s.objid) ~ '$TFAI_TEST_DB_RE')")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-DEPENDENCY: product/test role dependencies outside tfai_test_* databases: $bad"
}

tfai_harness_lock() {
  # A dedicated psql session holds the advisory lock until this shell exits (its stdin closes).
  coproc TFAI_HARNESS_LOCK_PROC { PGAPPNAME=tfai-test-harness psql "${TFAI_PG_SUPER_URL:?}" -XAtq -v ON_ERROR_STOP=1 2>&1; }
  echo "SELECT pg_try_advisory_lock($TFAI_HARNESS_LOCK_KEY);" >&"${TFAI_HARNESS_LOCK_PROC[1]}"
  local got=""
  read -r -t 20 got <&"${TFAI_HARNESS_LOCK_PROC[0]}" || true
  [ "$got" = "t" ] || _tfai_harness_fail "E-HARNESS-BUSY: another harness run holds this cluster"
}

tfai_reset_cluster() {
  # Caller must have run tfai_require_disposable and tfai_harness_lock.
  local db
  for db in $(_tfai_q "SELECT datname FROM pg_database WHERE datname ~ '$TFAI_TEST_DB_RE'"); do
    _tfai_q "DROP DATABASE \"$db\" WITH (FORCE)"
  done
  psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 \
    -c "DROP ROLE IF EXISTS tfai_app" -c "DROP ROLE IF EXISTS tfai_migrator" -c "DROP ROLE IF EXISTS tfai_svc"
  echo "TEST_CLUSTER_RESET"
}
