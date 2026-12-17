# shellcheck shell=bash
# Disposable test-cluster guard (C-04; REV-CHATGPT-006 S01R-04, REV-CHATGPT-007 S01R-04-R;
# FSD 0.3 FC-10.11). No flag can disable any check. Order of use:
#
#   tfai_require_disposable DB   name, endpoint, identity, marker (read-only)
#   tfai_harness_lock            session advisory lock in the canonical maintenance database
#   tfai_preflight               (under the lock) lock still held by this run, identity and marker
#                                again, inventory, dependencies
#   tfai_reset_cluster           runs tfai_preflight itself immediately before any DROP
#
#   E-HARNESS-NAME        target database matches tfai_test_[a-z0-9_]{1,40}
#   E-HARNESS-ENDPOINT    TFAI_PG_SUPER_URL is exactly postgresql://USER:PASSWORD@HOST:PORT/postgres
#                         (explicit port, canonical maintenance database, no query string, so no
#                         libpq parameter can redirect it); no libpq redirection variables PGHOST/PGHOSTADDR/PGPORT/PGDATABASE/
#                         PGSERVICE/PGSERVICEFILE/PGOPTIONS/PGSYSCONFDIR in the environment; HOST:PORT
#                         equal TFAI_DB_HOST:TFAI_DB_PORT; the cluster reached through the URL and the
#                         cluster reached through TFAI_DB_HOST/PORT report the same system identifier
#   E-HARNESS-MARKER      postgres database comment equals TFAI_DISPOSABLE_TEST_CLUSTER:<system_identifier>
#   E-HARNESS-INVENTORY   only postgres/template0/template1/tfai_test_* databases; only the bootstrap
#                         superuser, pg_*, tfai_app/tfai_migrator/tfai_svc, the WP-09a backup roles
#                         tfai_bk_owner/tfai_backup and tfai_test_* roles
#   E-HARNESS-DEPENDENCY  no product/test role dependency outside tfai_test_* databases
#   E-HARNESS-BUSY        another run holds the lock, or this run's lock session no longer holds it
#
# Advisory locks are scoped to one database; the canonical maintenance database makes every run
# contend for the same lock. Source this file. Needs TFAI_PG_SUPER_URL.
TFAI_DISPOSABLE_MARKER_PREFIX="TFAI_DISPOSABLE_TEST_CLUSTER:"
TFAI_HARNESS_LOCK_KEY=727274
TFAI_TEST_DB_RE='^tfai_test_[a-z0-9_]{1,40}$'
TFAI_SUPER_URL_RE='^postgresql://([A-Za-z0-9_]+):([^@/?#[:space:]]+)@([A-Za-z0-9.-]+):([0-9]{1,5})/postgres$'
TFAI_LIBPQ_REDIRECT_VARS="PGHOST PGHOSTADDR PGPORT PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGSYSCONFDIR"
TFAI_HARNESS_LOCK_PID=""

_tfai_harness_fail() { echo "$1" >&2; exit 3; }

_tfai_q() { psql "${TFAI_PG_SUPER_URL:?}" -XAtq -v ON_ERROR_STOP=1 -c "$1"; }

_tfai_urldecode() { local s="${1//+/ }"; printf '%b' "${s//%/\\x}"; }

tfai_cluster_marker() { echo "${TFAI_DISPOSABLE_MARKER_PREFIX}$(_tfai_q 'SELECT system_identifier FROM pg_control_system()')"; }

tfai_check_target() {  # DB: name, endpoint grammar, environment, actual identity (read-only)
  local db="${1:-}" v user pass host port via_url via_db
  [[ "$db" =~ $TFAI_TEST_DB_RE ]] || _tfai_harness_fail \
    "E-HARNESS-NAME: refusing database '$db': destructive harness steps require a name matching tfai_test_[a-z0-9_]{1,40}"
  for v in $TFAI_LIBPQ_REDIRECT_VARS; do
    [ -z "${!v+x}" ] || _tfai_harness_fail "E-HARNESS-ENDPOINT: libpq redirection variable $v is set in the environment; unset it"
  done
  [[ "${TFAI_PG_SUPER_URL:-}" =~ $TFAI_SUPER_URL_RE ]] || _tfai_harness_fail \
    "E-HARNESS-ENDPOINT: TFAI_PG_SUPER_URL must be exactly postgresql://USER:PASSWORD@HOST:PORT/postgres (explicit port, maintenance database postgres, no query string)"
  user="${BASH_REMATCH[1]}"; pass="$(_tfai_urldecode "${BASH_REMATCH[2]}")"; host="${BASH_REMATCH[3]}"; port="${BASH_REMATCH[4]}"
  [ "$host" = "${TFAI_DB_HOST:-127.0.0.1}" ] && [ "$port" = "${TFAI_DB_PORT:-5432}" ] || _tfai_harness_fail \
    "E-HARNESS-ENDPOINT: superuser endpoint $host:$port differs from test endpoint ${TFAI_DB_HOST:-127.0.0.1}:${TFAI_DB_PORT:-5432}"
  via_url="$(_tfai_q "SELECT system_identifier || ':' || current_database() FROM pg_control_system()")" \
    || _tfai_harness_fail "E-HARNESS-ENDPOINT: cannot reach the superuser URL"
  via_db="$(PGPASSWORD="$pass" psql -h "${TFAI_DB_HOST:-127.0.0.1}" -p "${TFAI_DB_PORT:-5432}" -U "$user" -d postgres \
              -XAtq -v ON_ERROR_STOP=1 -c "SELECT system_identifier || ':' || current_database() FROM pg_control_system()")" \
    || _tfai_harness_fail "E-HARNESS-ENDPOINT: cannot reach TFAI_DB_HOST:TFAI_DB_PORT"
  [ "$via_url" = "$via_db" ] && [ "${via_url#*:}" = "postgres" ] || _tfai_harness_fail \
    "E-HARNESS-ENDPOINT: the superuser URL and TFAI_DB_HOST/PORT reach different clusters ($via_url vs $via_db)"
}

tfai_check_marker() {
  local mark expect
  mark="$(_tfai_q "SELECT coalesce(shobj_description(oid, 'pg_database'), '') FROM pg_database WHERE datname = 'postgres'")" \
    || _tfai_harness_fail "E-HARNESS-MARKER: cannot read the cluster marker"
  expect="$(tfai_cluster_marker)" || _tfai_harness_fail "E-HARNESS-MARKER: cannot read the cluster system identifier"
  [ "$mark" = "$expect" ] || _tfai_harness_fail \
    "E-HARNESS-MARKER: cluster is not marked disposable, or the marker belongs to another cluster (see ops/mark_disposable_cluster.sh)"
}

tfai_check_inventory() {
  local bad
  bad="$(_tfai_q "SELECT string_agg(datname, ', ') FROM pg_database
                   WHERE datname NOT IN ('postgres', 'template0', 'template1') AND datname !~ '$TFAI_TEST_DB_RE'")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: cluster holds non-test database(s): $bad"
  bad="$(_tfai_q "SELECT string_agg(rolname, ', ') FROM pg_roles
                   WHERE oid <> 10 AND rolname !~ '^pg_' AND rolname NOT IN ('tfai_app', 'tfai_migrator', 'tfai_svc', 'tfai_bk_owner', 'tfai_backup')
                     AND rolname !~ '^tfai_test_[a-z0-9_]+$'")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-INVENTORY: cluster holds foreign role(s): $bad"
  bad="$(_tfai_q "SELECT string_agg(DISTINCT r.rolname || ' in ' || coalesce(d.datname, 'shared object ' || s.objid::text), ', ')
                    FROM pg_shdepend s JOIN pg_roles r ON r.oid = s.refobjid AND s.refclassid = 'pg_authid'::regclass
                    LEFT JOIN pg_database d ON d.oid = s.dbid
                   WHERE (r.rolname IN ('tfai_app', 'tfai_migrator', 'tfai_svc', 'tfai_bk_owner', 'tfai_backup') OR r.rolname ~ '^tfai_test_')
                     AND NOT (s.dbid <> 0 AND d.datname ~ '$TFAI_TEST_DB_RE')
                     AND NOT (s.dbid = 0 AND s.classid = 'pg_database'::regclass
                              AND (SELECT datname FROM pg_database WHERE oid = s.objid) ~ '$TFAI_TEST_DB_RE')")"
  [ -z "$bad" ] || _tfai_harness_fail "E-HARNESS-DEPENDENCY: product/test role dependencies outside tfai_test_* databases: $bad"
}

tfai_require_disposable() {  # DB: everything that can be checked without the lock
  tfai_check_target "${1:-}"
  tfai_check_marker
}

tfai_harness_lock() {
  # A dedicated psql session (in the maintenance database "postgres") holds the advisory lock
  # until this shell exits and closes its stdin.
  coproc TFAI_HARNESS_LOCK_PROC { PGAPPNAME=tfai-test-harness psql "${TFAI_PG_SUPER_URL:?}" -XAtq -v ON_ERROR_STOP=1 2>&1; }
  echo "SELECT pg_backend_pid() || '|' || pg_try_advisory_lock($TFAI_HARNESS_LOCK_KEY)::text;" >&"${TFAI_HARNESS_LOCK_PROC[1]}"
  local got=""
  read -r -t 20 got <&"${TFAI_HARNESS_LOCK_PROC[0]}" || true
  [ "${got#*|}" = "true" ] || _tfai_harness_fail "E-HARNESS-BUSY: another harness run holds this cluster"
  TFAI_HARNESS_LOCK_PID="${got%%|*}"
  tfai_preflight
}

tfai_preflight() {  # under the lock, immediately before destructive steps
  local held
  [[ "$TFAI_HARNESS_LOCK_PID" =~ ^[0-9]+$ ]] || _tfai_harness_fail "E-HARNESS-BUSY: this run does not hold the harness lock"
  held="$(_tfai_q "SELECT count(*) FROM pg_locks l JOIN pg_database d ON d.oid = l.database
                    WHERE l.locktype = 'advisory' AND l.objid = $TFAI_HARNESS_LOCK_KEY AND l.granted
                      AND l.pid = $TFAI_HARNESS_LOCK_PID AND d.datname = 'postgres'")"
  [ "$held" = "1" ] || _tfai_harness_fail "E-HARNESS-BUSY: this run's harness lock session no longer holds the lock"
  tfai_check_target "${TFAI_DB_NAME:-tfai_test_main}"
  tfai_check_marker
  tfai_check_inventory
}

tfai_reset_cluster() {
  # Re-validated immediately before acting (the caller may have spent minutes since locking).
  tfai_preflight
  local db
  for db in $(_tfai_q "SELECT datname FROM pg_database WHERE datname ~ '$TFAI_TEST_DB_RE'"); do
    _tfai_q "DROP DATABASE \"$db\" WITH (FORCE)"
  done
  psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 \
    -c "DROP ROLE IF EXISTS tfai_backup" -c "DROP ROLE IF EXISTS tfai_bk_owner" \
    -c "DROP ROLE IF EXISTS tfai_app" -c "DROP ROLE IF EXISTS tfai_migrator" -c "DROP ROLE IF EXISTS tfai_svc"
  echo "TEST_CLUSTER_RESET"
}
