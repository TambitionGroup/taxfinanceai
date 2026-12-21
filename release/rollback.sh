#!/usr/bin/env bash
# Roll back an upgrade made by release/upgrade.sh (FSD 1.0 FU-14 §17; OPS-002, OPS-007; release/upgrade.md §4).
# Run by the Operator from the same release checkout as the upgrade, with the same environment and
# TFAI_UPGRADE_DIR. It compares the database's applied migrations with pre_state.json:
#   * equal (the migration transaction never committed, or the upgrade stopped before it): nothing is restored;
#     the fence is turned off if the upgrade turned it on; prints "ROLLBACK_NOT_NEEDED".
#   * different (the migrations committed): the pre-upgrade archive is restored into a NEW database with the
#     previous release's code (TFAI_PREVIOUS_RELEASE_DIR, a checkout of that release): its ops/install_local.sh
#     creates TFAI_ROLLBACK_DB_NAME, its tfai_restore loads the archive, and the restored applied migrations and
#     schema head must equal pre_state.json; prints "ROLLBACK_RESTORED db=<name>". The restored instance is in
#     RESTORED_QUARANTINE until the Owner releases it; the upgraded database is left as it is, fenced, for
#     diagnosis (nothing is dropped). Switching the Worker to the restored database is a separate step
#     (release/upgrade.md §4); in production it needs the Owner's authorization.
# Required env: as upgrade.sh, plus for a restore TFAI_PG_SUPER_URL (local or QA cluster), TFAI_PREVIOUS_RELEASE_DIR,
#   TFAI_ROLLBACK_DB_NAME and TFAI_ROLLBACK_DB_URL (the restore connection to that database).
set -uo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_DB_NAME:?}" "${TFAI_UPGRADE_DIR:?}" "${TFAI_BACKUP_IDENTITY:?}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
# REL-R1-VER-003: the interpreter, resolved as release/upgrade.sh resolves it (release/python.sh): TFAI_PYTHON, else
# this checkout's .venv, else the main checkout's when this is a detached worktree; absolute, so that the previous
# release's checkout uses the same one
. "$PWD/release/python.sh"
PY="$(tfai_python "$PWD")"
DIR="$TFAI_UPGRADE_DIR"
[ -f "$DIR/steps.log" ] || { echo "ROLLBACK_REFUSED: $DIR holds no upgrade" >&2; exit 2; }
if ! tfai_python_usable "$PY"; then
  echo "E-ROLLBACK-PYTHON: no usable interpreter (${PY:-none found}): set TFAI_PYTHON to the Python of a .venv made" \
       "from requirements.lock; nothing was changed" >&2
  exit 1
fi
log() { echo "STEP ROLLBACK_$1 $2 $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DIR/steps.log"; echo "== ROLLBACK_$1 $2"; }
manage() { "$PY" manage.py "$@"; }
if [ ! -s "$DIR/pre_state.json" ]; then
  echo "ROLLBACK_NOT_NEEDED: the upgrade stopped before it recorded the pre-upgrade state (nothing was changed)"
  exit 0
fi
NOW="$(manage tfai_upgrade_migrate --state)" || { echo "ROLLBACK_FAILED: the database state cannot be read" >&2; exit 1; }
SAME="$("$PY" - "$DIR/pre_state.json" "$NOW" <<'PY'
import json, sys
pre = json.load(open(sys.argv[1], encoding="utf-8"))
now = json.loads(sys.argv[2])
same = (pre["applied"], pre["schema_head"]) == (now["applied"], now["schema_head"])
fence_was_ours = pre["mode"] == "NORMAL" and now["mode"] == "MAINTENANCE"
print(("yes" if same else "no") + (" fence-on" if fence_was_ours else ""))
PY
)"
if [ "${SAME%% *}" = yes ]; then
  log CHECK "OK migrations-unchanged"
  if [ "$SAME" = "yes fence-on" ] && grep -q "^STEP FENCE_ON OK" "$DIR/steps.log"; then
    manage tfai_maintenance --off || { log FENCE_OFF FAILED; exit 1; }
    log FENCE_OFF OK
  fi
  echo "ROLLBACK_NOT_NEEDED: no migration was committed; the database is as it was before the upgrade"
  exit 0
fi

log CHECK "OK migrations-committed"
: "${TFAI_PG_SUPER_URL:?}" "${TFAI_PREVIOUS_RELEASE_DIR:?}" "${TFAI_ROLLBACK_DB_NAME:?}" "${TFAI_ROLLBACK_DB_URL:?}"
ARCHIVE="$(cat "$DIR/backup_archive.txt" 2>/dev/null)"
[ -n "$ARCHIVE" ] && [ -f "$ARCHIVE" ] || { log RESTORE FAILED; echo "ROLLBACK_FAILED: no pre-upgrade archive recorded" >&2; exit 1; }
[ "$TFAI_ROLLBACK_DB_NAME" != "$TFAI_DB_NAME" ] || { echo "ROLLBACK_REFUSED: the rollback database must be a new one" >&2; exit 2; }
PREV="$TFAI_PREVIOUS_RELEASE_DIR"
log RESTORE START
( cd "$PREV" && TFAI_DB_NAME="$TFAI_ROLLBACK_DB_NAME" TFAI_PYTHON="$PY" ops/install_local.sh ) \
  || { log RESTORE FAILED; echo "ROLLBACK_FAILED: install of the previous release" >&2; exit 1; }
( cd "$PREV" && TFAI_DB_NAME="$TFAI_ROLLBACK_DB_NAME" TFAI_BACKUP_DB_URL="$TFAI_ROLLBACK_DB_URL" \
  "$PY" manage.py tfai_restore --archive "$ARCHIVE" --identity "$TFAI_BACKUP_IDENTITY" ) > "$DIR/restore.log" 2>&1 \
  || { log RESTORE FAILED; cat "$DIR/restore.log" >&2; echo "ROLLBACK_FAILED: restore" >&2; exit 1; }
RESTORED="$(TFAI_DB_NAME="$TFAI_ROLLBACK_DB_NAME" manage tfai_upgrade_migrate --state)" || { log RESTORE FAILED; exit 1; }
SAME="$("$PY" - "$DIR/pre_state.json" "$RESTORED" <<'PY'
import json, sys
pre = json.load(open(sys.argv[1], encoding="utf-8"))
now = json.loads(sys.argv[2])
print("yes" if (pre["applied"], pre["schema_head"]) == (now["applied"], now["schema_head"]) else "no")
PY
)"
[ "$SAME" = yes ] || { log RESTORE FAILED; echo "ROLLBACK_FAILED: the restored state differs from pre_state.json" >&2; exit 1; }
echo "$RESTORED" > "$DIR/rollback_state.json"
log RESTORE OK
echo "ROLLBACK_RESTORED db=$TFAI_ROLLBACK_DB_NAME (RESTORED_QUARANTINE; the Owner releases it and switches the Worker back, release/upgrade.md §4)"
