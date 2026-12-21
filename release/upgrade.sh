#!/usr/bin/env bash
# Upgrade one installation to the release checked out here (FSD 1.0 FU-14 §17; OPS-002, OPS-007; release/upgrade.md).
# Run by the Operator from the new release's checkout. Each step is logged to $TFAI_UPGRADE_DIR/steps.log as
# "STEP <name> START|OK|FAILED <UTC time>":
#   PREFLIGHT  nothing is written to the database: the interpreter (TFAI_PYTHON, else .venv/bin/python of this checkout,
#              else of the main checkout of this repository) imports psycopg and django; the tools the run needs are
#              installed; manage.py check; the applied migrations and schema head -> pre_state.json; the Worker
#              configuration (TFAI_UPGRADE_WORKER_CONFIG, below) -> worker_config.txt; one active account, read as
#              tfai_svc (tfai_upgrade_migrate --users, P-3, E-SECOND-USER) -> users_pre.json. REL-R1-REV-008
#   ROLES      WP-09a backup roles: with TFAI_PG_ADMIN_URL (the installer: cluster superuser or Neon project owner),
#              ops/db/10_backup_roles.sql creates them (needs TFAI_BACKUP_DB_PASSWORD); then tfai_bk roles-grant (the
#              database grants they need before the migration, ISSUE-0027) and tfai_bk roles-check -> roles.json.
#              Without TFAI_PG_ADMIN_URL the roles must already exist. Nothing in the database's data changes but
#              one OPERATOR audit event
#   INVENTORY  read-only, through the backup reading role (tfai_upgrade_migrate --inventory) -> inventory_pre.json:
#              one active account and, with TFAI_UPGRADE_EXPECT_COMPANIES=<n>, exactly n companies and no business row
#              (P-7, E-UPGRADE-NOT-EMPTY); counts only. REL-R1-REV-007
#   FENCE_ON   tfai_maintenance --on (waits for in-flight writers; mutating tools then give E-MAINTENANCE)
#   BACKUP     tfai_backup -> pre_upgrade.age, then tfai_backup_verify; or, with TFAI_UPGRADE_BACKUP=<archive>,
#              that archive verified and less than 24 hours old
#   FENCED_INVENTORY  under the fence, the same inventory again -> inventory.json (the premise still holds when no
#              writer can change it); a refusal stops before MIGRATE with the fence on and nothing changed
#   MIGRATE    tfai_upgrade_migrate: every pending migration in one transaction (an error rolls all back)
#   SMOKE      no pending migration; schema head equals the release's (worker/wrangler.toml SCHEMA_HEAD_MAX);
#              the instance binding is readable
#   FENCE_OFF  tfai_maintenance --off
# On a failure the script stops with the fence ON and prints "UPGRADE_FAILED step=<name>"; release/rollback.sh
# reads the recorded state and decides whether anything must be restored. Success prints "UPGRADE_OK".
# Required env: TFAI_DB_NAME, TFAI_DB_HOST, TFAI_DB_PORT, TFAI_OPERATOR_DB_PASSWORD, TFAI_DB_PASSWORD,
#   TFAI_SECRET_KEY, TFAI_BACKUP_DB_URL, TFAI_UPGRADE_DIR, TFAI_BACKUP_RECIPIENT (age public key),
#   TFAI_BACKUP_IDENTITY (age identity file, for the verify step).
#   TFAI_UPGRADE_WORKER_CONFIG: the production Worker configuration prepared for this release (release/worker_config.py
#   check, P-4), with TFAI_UPGRADE_WORKER_BUILD: the output directory of its `wrangler deploy --dry-run --outdir`; or
#   QA_SKIP for a tfai_qa_* or tfai_test_* database (the QA Worker is configured by release/qa/qa_run.sh).
# Optional: TFAI_UPGRADE_BACKUP (an existing archive), TFAI_PYTHON, TFAI_PG_ADMIN_URL with TFAI_BACKUP_DB_PASSWORD,
#   TFAI_UPGRADE_EXPECT_COMPANIES (an installation meant to hold no Owner data: its number of companies, P-7).
# TFAI_BACKUP_DB_URL may be the Operator's own tfai_migrator login on a cluster without a superuser (Neon): the backup
#   then reads through tfai_bk_owner (ISSUE-0027, operations/backup.py).
# QA project only: TFAI_UPGRADE_BACKUP=QA_NO_BACKUP skips the BACKUP step ("STEP BACKUP SKIPPED_QA") for a database
#   named tfai_qa_* or tfai_test_* whose data class is SYNTHETIC; anything else is refused at PREFLIGHT, before the
#   fence. Reason: on Neon the archive backup needs the WP-09a backup role (R0's tfai_backup needs EXECUTE on
#   functions that only a superuser has there; release/upgrade.md P-5). A production database is never skipped.
# Test seam (tfai_test_* databases only): TFAI_UPGRADE_FAULT=smoke fails the SMOKE step after the commit;
#   TFAI_UPGRADE_FAULT=skip_unfenced_checks leaves out PREFLIGHT's account check and the INVENTORY step, so that the
#   FENCED_INVENTORY step's own refusal can be shown.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_DB_NAME:?}" "${TFAI_OPERATOR_DB_PASSWORD:?}" "${TFAI_DB_PASSWORD:?}" "${TFAI_SECRET_KEY:?}"
: "${TFAI_BACKUP_DB_URL:?}" "${TFAI_UPGRADE_DIR:?}" "${TFAI_BACKUP_RECIPIENT:?}" "${TFAI_BACKUP_IDENTITY:?}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
REPO="$PWD"
# REL-R1-REV-008: a new detached worktree has no .venv of its own (.venv is not in Git); the main checkout's is used
PY="${TFAI_PYTHON:-}"
if [ -z "$PY" ]; then
  MAIN_TREE="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && MAIN_TREE="$(dirname "$MAIN_TREE")"
  for c in "$REPO/.venv/bin/python" "${MAIN_TREE:+$MAIN_TREE/.venv/bin/python}"; do
    if [ -n "$c" ] && [ -x "$c" ]; then PY="$c"; break; fi
  done
fi
case "$PY" in ""|/*) ;; *) PY="$REPO/$PY" ;; esac
TEST_DB=no; [[ "$TFAI_DB_NAME" == tfai_test_* ]] && TEST_DB=yes
FAULT="${TFAI_UPGRADE_FAULT:-}"; [ "$TEST_DB" = yes ] || FAULT=""
INV_ARGS=(--inventory)
[ -n "${TFAI_UPGRADE_EXPECT_COMPANIES:-}" ] && INV_ARGS+=(--expect-companies "$TFAI_UPGRADE_EXPECT_COMPANIES")
DIR="$TFAI_UPGRADE_DIR"
mkdir -p "$DIR"
if [ -e "$DIR/steps.log" ]; then echo "UPGRADE_REFUSED: $DIR already holds an upgrade; use a new directory" >&2; exit 2; fi
log() { echo "STEP $1 $2 $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DIR/steps.log"; echo "== $1 $2"; }
fail() { log "$1" FAILED; echo "UPGRADE_FAILED step=$1 (the fence stays on; see release/upgrade.md, then release/rollback.sh)" >&2; exit 1; }
manage() { "$PY" manage.py "$@"; }
# R1A-REV-003: psql on the connection string in the variable $1 with no password on its command line: the argument is
# the string without its password, which psql gets in its environment only (PGPASSWORD; ops/pg_target.py).
psql_env() {
  local t
  t="$("$PY" ops/pg_target.py "$1" </dev/null)" || return 2
  shift
  PGPASSWORD="${t%%$'\n'*}" psql "${t#*$'\n'}" "$@"
}

echo "release_commit=$(git rev-parse HEAD 2>/dev/null || echo unknown) db=$TFAI_DB_NAME" > "$DIR/release.txt"

log PREFLIGHT START
if [ -z "$PY" ] || [ ! -x "$PY" ] || ! "$PY" -c 'import psycopg, django' 2>/dev/null; then
  echo "E-UPGRADE-PYTHON: no usable interpreter (${PY:-none found}): set TFAI_PYTHON to the Python of a .venv made from" \
       "requirements.lock (pip install --require-hashes -r requirements.lock); nothing was changed" >&2
  fail PREFLIGHT
fi
NEED=(git)
[ "${TFAI_UPGRADE_BACKUP:-}" = QA_NO_BACKUP ] || NEED+=(age)
[ -n "${TFAI_PG_ADMIN_URL:-}" ] && NEED+=(psql)
for t in "${NEED[@]}"; do
  command -v "$t" >/dev/null || { echo "E-UPGRADE-TOOL: $t is not installed; nothing was changed" >&2; fail PREFLIGHT; }
done
manage check --fail-level WARNING || fail PREFLIGHT
manage tfai_upgrade_migrate --state > "$DIR/pre_state.json" || fail PREFLIGHT
CLASS="$(manage tfai_contract | "$PY" -c 'import json,sys;print(json.load(sys.stdin)["data_class"])')" || fail PREFLIGHT
QA_DB=no; [[ "$TFAI_DB_NAME" =~ ^tfai_(qa|test)_[a-z0-9_]{1,40}$ ]] && QA_DB=yes
case "${TFAI_UPGRADE_WORKER_CONFIG:-}" in
  "") echo "E-UPGRADE-WORKER-CONFIG: TFAI_UPGRADE_WORKER_CONFIG is not set: prepare the release's Worker configuration" \
           "and its dry-run build first (release/upgrade.md P-4); nothing was changed" >&2
      fail PREFLIGHT ;;
  QA_SKIP)
      if [ "$QA_DB" != yes ]; then
        echo "E-UPGRADE-WORKER-CONFIG: QA_SKIP is for a tfai_qa_* or tfai_test_* database only; nothing was changed" >&2
        fail PREFLIGHT
      fi
      echo "WORKER_CONFIG SKIPPED_QA" > "$DIR/worker_config.txt" ;;
  *)  "$PY" release/worker_config.py check --config "$TFAI_UPGRADE_WORKER_CONFIG" --data-class "$CLASS" \
          --build "${TFAI_UPGRADE_WORKER_BUILD:-$DIR/no-build}" > "$DIR/worker_config.txt" || fail PREFLIGHT ;;
esac
if [ "$FAULT" != skip_unfenced_checks ]; then
  manage tfai_upgrade_migrate --users > "$DIR/users_pre.json" || fail PREFLIGHT
fi
if [ "${TFAI_UPGRADE_BACKUP:-}" = QA_NO_BACKUP ]; then
  if [ "$QA_DB" != yes ] || [ "$CLASS" != SYNTHETIC ]; then
    echo "E-UPGRADE-BACKUP-SKIP: QA_NO_BACKUP needs a tfai_qa_* or tfai_test_* database of data class SYNTHETIC" \
         "(this one: $TFAI_DB_NAME, $CLASS); nothing was changed" >&2
    fail PREFLIGHT
  fi
fi
log PREFLIGHT OK

log ROLES START
if [ -n "${TFAI_PG_ADMIN_URL:-}" ]; then
  if [ -z "${TFAI_BACKUP_DB_PASSWORD:-}" ]; then
    echo "E-BK-ROLES-MISSING: TFAI_BACKUP_DB_PASSWORD is required with TFAI_PG_ADMIN_URL" >&2
    fail ROLES
  fi
  # The first-time tfai_backup password never goes on a command line: psql takes it from its environment, and the
  # administrator's password as well (psql_env).
  psql_env TFAI_PG_ADMIN_URL -X -q -v ON_ERROR_STOP=1 > "$DIR/roles_script.log" <<'SQL' || fail ROLES
\getenv backup_password TFAI_BACKUP_DB_PASSWORD
\i ops/db/10_backup_roles.sql
SQL
fi
manage tfai_bk roles-grant > "$DIR/roles.json" || fail ROLES
log ROLES OK

if [ "$FAULT" = skip_unfenced_checks ]; then
  log INVENTORY SKIPPED_TEST
else
  log INVENTORY START
  manage tfai_upgrade_migrate "${INV_ARGS[@]}" > "$DIR/inventory_pre.json" || fail INVENTORY
  log INVENTORY OK
fi

log FENCE_ON START
manage tfai_maintenance --on || fail FENCE_ON
log FENCE_ON OK

if [ "${TFAI_UPGRADE_BACKUP:-}" = QA_NO_BACKUP ]; then
  log BACKUP SKIPPED_QA
else
log BACKUP START
if [ -n "${TFAI_UPGRADE_BACKUP:-}" ]; then
  ARCHIVE="$TFAI_UPGRADE_BACKUP"
else
  ARCHIVE="$DIR/pre_upgrade.age"
  manage tfai_backup --out "$ARCHIVE" --recipient "$TFAI_BACKUP_RECIPIENT" || fail BACKUP
fi
manage tfai_backup_verify --archive "$ARCHIVE" --identity "$TFAI_BACKUP_IDENTITY" > "$DIR/backup_verify.json" || fail BACKUP
"$PY" - "$DIR/backup_verify.json" <<'PY' || fail BACKUP
import datetime, json, sys
lines = [l for l in open(sys.argv[1], encoding="utf-8").read().splitlines() if l.startswith("{")]
created = datetime.datetime.fromisoformat(json.loads(lines[-1])["created_at"])
age = datetime.datetime.now(datetime.timezone.utc) - created
if age > datetime.timedelta(hours=24):
    sys.exit(f"E-UPGRADE-BACKUP-OLD: the backup is {age} old; a backup less than 24 hours old is required")
print(f"backup verified, {age} old")
PY
echo "$ARCHIVE" > "$DIR/backup_archive.txt"
log BACKUP OK
fi

log FENCED_INVENTORY START
manage tfai_upgrade_migrate "${INV_ARGS[@]}" > "$DIR/inventory.json" || fail FENCED_INVENTORY
log FENCED_INVENTORY OK

log MIGRATE START
manage tfai_upgrade_migrate || fail MIGRATE
log MIGRATE OK

log SMOKE START
manage migrate --database operator --check --noinput >/dev/null || fail SMOKE
WANT="$(sed -n 's/^SCHEMA_HEAD_MAX *= *"\{0,1\}\([0-9]*\)"\{0,1\}.*/\1/p' worker/wrangler.toml | head -1)"
HEAD_NOW="$(manage tfai_upgrade_migrate --state | "$PY" -c 'import json,sys;print(json.load(sys.stdin)["schema_head"])')" || fail SMOKE
[ -n "$WANT" ] && [ "$HEAD_NOW" = "$WANT" ] || { echo "schema head $HEAD_NOW, release expects $WANT" >&2; fail SMOKE; }
manage tfai_contract > "$DIR/binding.json" || fail SMOKE
if [ "$FAULT" = smoke ]; then
  echo "E-UPGRADE-INJECTED: smoke fault" >&2; fail SMOKE
fi
manage tfai_upgrade_migrate --state > "$DIR/post_state.json" || fail SMOKE
log SMOKE OK

log FENCE_OFF START
manage tfai_maintenance --off || fail FENCE_OFF
log FENCE_OFF OK
echo "UPGRADE_OK schema_head=$HEAD_NOW"
