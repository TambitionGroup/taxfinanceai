#!/usr/bin/env bash
# QA run of one release commit (FSD 1.0 FU-14 §17 QA entry; OPS-002, OPS-006, OPS-007; release/qa/README.md).
# Owner-run in WSL: the builder's cloud container cannot reach the Neon or Cloudflare hosts (Owner instruction
# 2026-12-16 15:41 UTC "QA环境也做"). Synthetic data only; free plans; the production Worker "taxfinanceai" and the
# production Neon project are never used.
#
# Phases (each logged to the run directory and summarized at the end; no secret is printed):
#   1 PRECHECK   tools, Python venv, wrangler login
#   2 GUARD      the pasted owner URL must belong to the QA project: database neondb carries the Stage 3 marker
#                tables test_key and backup_chunk and no TaxFinanceAI table; anything else stops with nothing changed
#   3 TREES      the R0 release (tag v0.1.0-phase1) and the release commit in temporary git worktrees
#   4 UPGRADE    a new database with R0 and synthetic data (one Owner, one company with profile, bank account, statement
#                mapping; written through tfai_api_call), then release/upgrade.sh of the commit: UPGRADE_OK, counts
#                unchanged, schema head of the release, membership OWNER only, removed tools gone, a write works
#   5 INTERRUPT  a second such database; a lock on tfai_instance holds the migration transaction open half-way, the
#                upgrade process is killed there; the database must be unchanged (fence on), release/rollback.sh must
#                answer ROLLBACK_NOT_NEEDED and turn the fence off, and a new upgrade must succeed
#   6 WORKER     the commit's Worker deployed as "taxfinanceai-qa" (own KV namespace and secrets) against the UPGRADE
#                database; /healthz (schema head, binding, data class), registration, unauthenticated /mcp and /app,
#                OAuth metadata; `wrangler tail` outcomes (any exceededCpu fails)
#   7 SUMMARY    one block to paste into the project thread
# Not run on Neon until WP-09a (release/upgrade.md P-5): the pre-upgrade archive backup (R0's tfai_backup needs EXECUTE
# on functions only a superuser has there; the upgrades below use TFAI_UPGRADE_BACKUP=QA_NO_BACKUP, allowed only for
# SYNTHETIC tfai_qa_* databases) and the post-commit rollback by restore (the R0 restore needs session_replication_role,
# which Neon does not grant). Both are builder-tested on the local cluster.
#
# Usage, from your taxfinanceai checkout in WSL (README):  bash release/qa/qa_run.sh <commit> [--database-only]
# Requirements: git, psql 16 or 17, the Python 3.12 venv of this repository (.venv of this tree or of the main
# checkout, or TFAI_PYTHON), curl, jq; for the Worker phase Node 22 with npx and wrangler logged in.
# State: ~/.tfai-qa (mode 700): kv_id, runs/<run>/ (logs and JSON results, no secrets). No password, key or connection
# string is kept in a file (WP00-REV-003): each run generates its own and they end with it.
set -euo pipefail
# npx never stops to ask before fetching wrangler: its prompt would be hidden by the redirections below.
export npm_config_yes=true

WORKER_NAME="taxfinanceai-qa"
R0_TAG="v0.1.0-phase1"
STATE="${TFAI_QA_STATE:-$HOME/.tfai-qa}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

COMMIT="${1:-}"; MODE="${2:-}"
[ -n "$COMMIT" ] || die "usage: bash release/qa/qa_run.sh <commit> [--database-only]"
case "$MODE" in ""|--database-only) ;; *) die "unknown option $MODE";; esac

# ---------------------------------------------------------------- 1. precheck
step "1/7 Precheck"
# MSYS2 UCRT64 and Git Bash are not the WSL environment (Known issue KI-05): no psql 17, a Windows venv
# layout, and no process groups for the INTERRUPT phase. Stop before anything is read or changed.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) die "run this in the Ubuntu-24.04 (WSL) terminal, not MSYS2 UCRT64 or Git Bash (KI-05; release/qa/README.md section 3)";;
esac
for t in git psql curl jq mkfifo setsid; do command -v "$t" >/dev/null || die "missing tool: $t"; done
PSQL_MAJOR="$(psql --version | sed -E 's/^[^0-9]*([0-9]+).*/\1/')"
[ "$PSQL_MAJOR" -ge 16 ] || die "psql 16 or 17 is required (found $PSQL_MAJOR)"
MAIN_TREE="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)")"
PY="${TFAI_PYTHON:-}"
if [ -z "$PY" ]; then
  for c in "$REPO/.venv/bin/python" "$MAIN_TREE/.venv/bin/python"; do
    if [ -x "$c" ]; then PY="$c"; break; fi
  done
fi
[ -n "$PY" ] && [ -x "$PY" ] || die "no Python venv at $PY (set TFAI_PYTHON)"
"$PY" -c 'import psycopg, django' 2>/dev/null || die "the venv lacks psycopg/django (pip install --require-hashes -r requirements.lock)"
if [ "$MODE" != "--database-only" ]; then
  command -v npx >/dev/null || die "missing tool: npx (Node 22)"
  npx wrangler whoami >/dev/null 2>&1 || die "wrangler is not logged in: run npx wrangler login"
fi
mkdir -p "$STATE/runs" && chmod 700 "$STATE"
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)"
RUN="$STATE/runs/$RUN_ID"; mkdir -p "$RUN"
echo "run directory: $RUN"

# ---------------------------------------------------------------- 2. QA project guard
step "2/7 QA project URL"
OWNER_URL="${TFAI_QA_OWNER_URL:-}"
if [ -z "$OWNER_URL" ]; then
  read -rsp "Paste the QA project owner URL (Neon Console > tfai-stage3-qa-synthetic > Connect, database neondb, pooling OFF): " OWNER_URL; echo
fi
[ -n "$OWNER_URL" ] || die "empty URL"
# The input is hidden, so a paste can arrive as the Console's psql line, quoted, with an env-name prefix, or twice.
# Normalize what is unambiguous; stop on the rest without printing the URL.
OWNER_URL="$("$PY" - "$OWNER_URL" <<'PY'
import re, sys, urllib.parse as u
s = sys.argv[1].strip()
s = re.sub(r"^psql\s+", "", s)
s = re.sub(r"^[A-Z][A-Z0-9_]*=", "", s)
if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"":
    s = s[1:-1].strip()
def stop(msg):
    print(msg, file=sys.stderr); sys.exit(2)
if s.count("://") != 1:
    stop("the pasted text holds more than one URL or none (pasted twice? the input is hidden): paste it once")
p = u.urlsplit(s)
if p.scheme not in ("postgresql", "postgres") or not p.hostname or re.search(r"\s|['\"]", s):
    stop("not a postgresql:// URL: paste only the connection string")
allowed = {"sslmode", "channel_binding", "connect_timeout", "application_name", "options"}
pairs = u.parse_qsl(p.query, keep_blank_values=True)
bad = sorted({k for k, v in pairs if k not in allowed or "=" in v or not v})
if bad:
    stop("unsupported or malformed URL parameter(s): " + ", ".join(bad))
print(u.urlunsplit(p._replace(query=u.urlencode(pairs, safe=":/"))))
PY
)" || die "the pasted URL was not used (nothing changed)"
case "$OWNER_URL" in *-pooler.*) die "use the direct URL (connection pooling OFF)";; esac
export PGSSLMODE="${PGSSLMODE:-require}" PGCONNECT_TIMEOUT=20
urlpart() { "$PY" - "$OWNER_URL" "$1" "${2:-}" <<'PY'
import sys, urllib.parse as u
p = u.urlsplit(sys.argv[1])
what, db = sys.argv[2], sys.argv[3]
print({"host": p.hostname or "", "port": str(p.port or 5432), "db": p.path.lstrip("/"),
       "url": u.urlunsplit(p._replace(path="/" + db))}[what])
PY
}
[ "$(urlpart db)" = "neondb" ] || die "the URL must name the database neondb"
MARK="$(psql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tablename IN ('test_key','backup_chunk')")" \
  || die "cannot connect with this URL"
[ "$MARK" = "2" ] || die "neondb lacks the Stage 3 QA markers (test_key, backup_chunk): not the QA project; nothing changed"
[ "$(psql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE tablename='tfai_company'")" = "0" ] \
  || die "neondb holds TaxFinanceAI tables: refusing; nothing changed"
DB_HOST="$(urlpart host)"; DB_PORT="$(urlpart port)"
echo "QA project confirmed (marker tables present, no product tables in neondb)."

# ---------------------------------------------------------------- 3. release trees
step "3/7 Release trees"
git -C "$REPO" fetch -q origin "refs/tags/$R0_TAG:refs/tags/$R0_TAG" 2>/dev/null || true
git -C "$REPO" rev-parse -q --verify "refs/tags/$R0_TAG^{commit}" >/dev/null || die "tag $R0_TAG not found"
FULL="$(git -C "$REPO" rev-parse -q --verify "$COMMIT^{commit}")" || die "commit $COMMIT is not in this clone (git fetch origin <branch>)"
SHORT="${FULL:0:7}"
TMP="$(mktemp -d /tmp/tfai-qa.XXXXXX)"
LOCK_PID=""; UPG_PID=""
cleanup() {
  [ -n "$UPG_PID" ] && kill -KILL -- "-$UPG_PID" 2>/dev/null || true
  [ -n "$LOCK_PID" ] && kill "$LOCK_PID" 2>/dev/null || true
  git -C "$REPO" worktree remove --force "$TMP/r0" >/dev/null 2>&1 || true
  git -C "$REPO" worktree remove --force "$TMP/rel" >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT
git -C "$REPO" worktree add -q --detach "$TMP/r0" "$R0_TAG"
git -C "$REPO" worktree add -q --detach "$TMP/rel" "$FULL"
R0_SHA="$(git -C "$TMP/r0" rev-parse HEAD)"
HEAD_WANT="$(sed -n 's/^SCHEMA_HEAD_MAX *= *"\{0,1\}\([0-9]*\)"\{0,1\}.*/\1/p' "$TMP/rel/worker/wrangler.toml" | head -1)"
[ -x "$TMP/rel/release/upgrade.sh" ] || [ -f "$TMP/rel/release/upgrade.sh" ] || die "commit $SHORT has no release/upgrade.sh"
echo "R0 $R0_TAG at ${R0_SHA:0:7}; release commit $SHORT (schema head $HEAD_WANT)"

# ---------------------------------------------------------------- secrets of this run (WP00-REV-003)
# No password, key or connection string is kept in a file. Every secret is generated for this run and held in this
# process's environment only; it ends with the run. The QA roles are shared by the QA databases and R0's install never
# ALTERs an existing role, so the roles get this run's passwords here, through the owner URL, as SCRAM-SHA-256
# verifiers: psql reads them from its environment, so neither a command line nor the server sees a password. The new
# databases are bootstrapped, and the Worker gets its secrets, with this run's values. The password file that earlier
# versions of this script kept is removed. A Worker left from an earlier run cannot reach the database after this
# (its DATABASE_URL holds the old password) until a run with the WORKER phase deploys it again.
umask 077
if [ -e "$STATE/secrets.env" ]; then
  rm -f -- "$STATE/secrets.env" || die "cannot remove $STATE/secrets.env"
  echo "Removed $STATE/secrets.env: earlier versions of this script kept the QA passwords there (WP00-REV-003)."
fi
rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
TFAI_OPERATOR_DB_PASSWORD="$(rnd)"; TFAI_DB_PASSWORD="$(rnd)"; TFAI_SECRET_KEY="$(rnd)"; TFAI_QA_OWNER_PASSWORD="$(rnd)"
TFAI_CHANNEL_KEY="$("$PY" -c 'import secrets;print(secrets.token_hex(32))')"
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_SECRET_KEY TFAI_CHANNEL_KEY TFAI_QA_OWNER_PASSWORD
scram() {  # ENV_NAME -> the SCRAM-SHA-256 verifier of the password in that variable (RFC 5802/7677, as PostgreSQL)
  "$PY" - "$1" <<'PY'
import base64, hashlib, hmac, os, secrets, sys
pw, salt, n = os.environ[sys.argv[1]].encode(), secrets.token_bytes(16), 4096
salted = hashlib.pbkdf2_hmac("sha256", pw, salt, n)
key = lambda name: hmac.new(salted, name, "sha256").digest()
b64 = lambda b: base64.b64encode(b).decode()
print(f"SCRAM-SHA-256${n}:{b64(salt)}${b64(hashlib.sha256(key(b'Client Key')).digest())}:{b64(key(b'Server Key'))}")
PY
}
QA_MIGRATOR_VERIFIER="$(scram TFAI_OPERATOR_DB_PASSWORD)" QA_APP_VERIFIER="$(scram TFAI_DB_PASSWORD)" \
  psql "$OWNER_URL" -XAtq -v ON_ERROR_STOP=1 >/dev/null 2>&1 <<'SQL' || die "cannot give the QA roles this run's passwords"
\getenv migrator QA_MIGRATOR_VERIFIER
\getenv app QA_APP_VERIFIER
SELECT format('ALTER ROLE tfai_migrator PASSWORD %L', :'migrator') WHERE EXISTS (SELECT FROM pg_roles WHERE rolname = 'tfai_migrator') \gexec
SELECT format('ALTER ROLE tfai_app PASSWORD %L', :'app') WHERE EXISTS (SELECT FROM pg_roles WHERE rolname = 'tfai_app') \gexec
SQL
# upgrade.sh requires a backup recipient and identity; with QA_NO_BACKUP they are not used (no age needed)
AGE_PUB="unused-qa-no-backup"; AGE_KEY="/dev/null"
export TFAI_PYTHON="$PY" TFAI_DB_HOST="$DB_HOST" TFAI_DB_PORT="$DB_PORT" TFAI_PG_SUPER_URL="$OWNER_URL"
export TFAI_BACKUP_RECIPIENT="$AGE_PUB" TFAI_BACKUP_IDENTITY="$AGE_KEY"
STAMP="$(date -u +%m%d%H%M)"

r0_world() {  # LABEL DB -> R0 installed, bootstrapped, one Google-style identity bound, synthetic company
  local label="$1" db="$2" email="qa-owner-$1@synthetic.invalid" pwf out
  ( cd "$TMP/r0" && TFAI_DB_NAME="$db" bash ops/install_local.sh ) > "$RUN/install_$label.log" 2>&1 \
    || { tail -5 "$RUN/install_$label.log" >&2; die "R0 install of $db failed (log $RUN/install_$label.log)"; }
  pwf="$(mktemp "$TMP/pw.XXXXXX")"; printf '%s' "$TFAI_QA_OWNER_PASSWORD" > "$pwf"  # $TMP goes at exit
  out="$(cd "$TMP/r0" && TFAI_DB_NAME="$db" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator \
         "$PY" manage.py tfai_bootstrap --email "$email" --password-file "$pwf" 2>&1)" || { rm -f "$pwf"; echo "$out" | tail -3 >&2; die "bootstrap of $db failed"; }
  rm -f "$pwf"
  out="$(cd "$TMP/r0" && TFAI_DB_NAME="$db" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator \
         "$PY" manage.py tfai_identity_bind --email "$email" --sub "qa-synthetic-$label-$("$PY" -c 'import secrets;print(secrets.token_hex(8))')" 2>&1)" \
    || { echo "$out" | tail -3 >&2; die "identity bind on $db failed"; }
  W_UID="$(echo "$out" | sed -n 's/.*IDENTITY_BOUND user_id=\([0-9]*\) connection_id=\([0-9a-f-]*\).*/\1/p')"
  W_CONN="$(echo "$out" | sed -n 's/.*IDENTITY_BOUND user_id=\([0-9]*\) connection_id=\([0-9a-f-]*\).*/\2/p')"
  [ -n "$W_UID" ] && [ -n "$W_CONN" ] || die "identity bind on $db gave no ids"
  ( cd "$TMP/r0" && TFAI_DB_NAME="$db" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator \
    "$PY" manage.py tfai_entitlement --email "$email" --grant COMPANY_CREATE ) >/dev/null || die "entitlement on $db failed"
  W_SEED="$(TFAI_DB_NAME="$db" "$PY" "$HERE/qa_seed.py" seed --user-id "$W_UID" --connection-id "$W_CONN" --label "$label")" \
    || die "synthetic data on $db failed"
}
state_of() { TFAI_QA_DB_URL="$(urlpart url "$1")" "$PY" "$HERE/qa_seed.py" state; }
jget() { echo "$1" | jq -r "$2"; }
upgrade() {  # DB DIR -> runs the release's upgrade.sh, output in DIR.out (BACKUP skipped: upgrade.md P-5)
  ( cd "$TMP/rel" && TFAI_DB_NAME="$1" TFAI_BACKUP_DB_URL="$(urlpart url "$1")" TFAI_UPGRADE_DIR="$2" \
    TFAI_UPGRADE_BACKUP=QA_NO_BACKUP bash release/upgrade.sh ) > "$2.out" 2>&1
}
rollback() {
  ( cd "$TMP/rel" && TFAI_DB_NAME="$1" TFAI_BACKUP_DB_URL="$(urlpart url "$1")" TFAI_UPGRADE_DIR="$2" \
    bash release/rollback.sh ) > "$2.rollback.out" 2>&1
}
RESULT_U="NOT_RUN"; RESULT_K="NOT_RUN"; RESULT_W="NOT_RUN"; NOTE_U=""; NOTE_K=""; NOTE_W=""

# ---------------------------------------------------------------- 4. upgrade with synthetic R0 data
step "4/7 UPGRADE: R0 with synthetic data, then release/upgrade.sh of $SHORT"
DB_U="tfai_qa_${SHORT}_u${STAMP}"
r0_world u "$DB_U"; CID_U="$(jget "$W_SEED" .company_id)"; UID_U="$W_UID"; CONN_U="$W_CONN"
BEFORE="$(state_of "$DB_U")"; echo "$BEFORE" > "$RUN/u_before.json"
echo "database $DB_U: R0 schema head $(jget "$BEFORE" .schema_head), $(jget "$BEFORE" '.counts | to_entries | map("\(.key)=\(.value)") | join(" ")')"
if upgrade "$DB_U" "$RUN/upgrade_u"; then
  AFTER="$(state_of "$DB_U")"; echo "$AFTER" > "$RUN/u_after.json"
  WRITE="$(TFAI_DB_NAME="$DB_U" "$PY" "$HERE/qa_seed.py" write --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$CID_U")"
  CHECKS="$(jq -n --argjson b "$BEFORE" --argjson a "$AFTER" --argjson w "$WRITE" --arg want "$HEAD_WANT" '
    {upgrade_ok: true, counts_unchanged: ($a.counts == $b.counts), schema_head: ($a.schema_head|tostring == $want),
     mode_normal: ($a.mode == "NORMAL"), owner_only: ($a.membership_roles == ["OWNER"]),
     removed_tools_gone: ($a.removed_tools_present == 0), one_upgrade_audit: ($a.upgrade_audit_events == 1),
     write_after: ($w.ok == true)}')"
  echo "$CHECKS" > "$RUN/u_checks.json"
  if [ "$(echo "$CHECKS" | jq 'all(.[]; . == true)')" = true ] && grep -q "UPGRADE_OK" "$RUN/upgrade_u.out"; then
    RESULT_U="PASS"
  else
    RESULT_U="FAIL"; NOTE_U="checks: $(echo "$CHECKS" | jq -c 'with_entries(select(.value != true)) | keys')"
  fi
else
  RESULT_U="FAIL"; NOTE_U="$({ grep -o 'UPGRADE_FAILED step=[A-Z_]*' "$RUN/upgrade_u.out" || true; } | head -1) $({ grep -o 'E-[A-Z-]*' "$RUN/upgrade_u.out" || true; } | head -1)"
fi
echo "UPGRADE: $RESULT_U $NOTE_U"

# ---------------------------------------------------------------- 5. interrupted upgrade and rollback
step "5/7 INTERRUPT: upgrade killed inside the migration transaction, then rollback and a new upgrade"
DB_K="tfai_qa_${SHORT}_k${STAMP}"
r0_world k "$DB_K"
BEFORE_K="$(state_of "$DB_K")"; echo "$BEFORE_K" > "$RUN/k_before.json"
K_URL="$(urlpart url "$DB_K")"
mkfifo "$RUN/lock.fifo"
psql "$K_URL" -XAtq < "$RUN/lock.fifo" > "$RUN/lock.out" 2>&1 &
LOCK_PID=$!
exec 7>"$RUN/lock.fifo"
echo "BEGIN; LOCK TABLE public.tfai_instance IN ACCESS SHARE MODE; SELECT 'LOCKED';" >&7
for _ in $(seq 1 60); do grep -q LOCKED "$RUN/lock.out" && break; sleep 1; done
grep -q LOCKED "$RUN/lock.out" || die "could not take the test lock on $DB_K"
( cd "$TMP/rel" && TFAI_DB_NAME="$DB_K" TFAI_BACKUP_DB_URL="$K_URL" TFAI_UPGRADE_DIR="$RUN/upgrade_k" \
  TFAI_UPGRADE_BACKUP=QA_NO_BACKUP exec setsid bash release/upgrade.sh ) > "$RUN/upgrade_k.out" 2>&1 &
UPG_PID=$!
BLOCKED_AT=""
for _ in $(seq 1 600); do
  WAITING="$(psql "$K_URL" -XAtq -c "SELECT count(*) FROM pg_locks l JOIN pg_class c ON c.oid = l.relation
             WHERE c.relname = 'tfai_instance' AND NOT l.granted")" || WAITING=0
  if [ "$WAITING" != "0" ] && grep -q "^STEP MIGRATE START" "$RUN/upgrade_k/steps.log" 2>/dev/null; then
    BLOCKED_AT="$(date -u +%H:%M:%SZ)"; break
  fi
  kill -0 "$UPG_PID" 2>/dev/null || break
  sleep 1
done
if [ -n "$BLOCKED_AT" ]; then
  kill -KILL -- "-$UPG_PID" 2>/dev/null || true; wait "$UPG_PID" 2>/dev/null || true; UPG_PID=""
  echo "ROLLBACK;" >&7; exec 7>&-; wait "$LOCK_PID" 2>/dev/null || true; LOCK_PID=""
  for _ in $(seq 1 120); do [ "$(jget "$(state_of "$DB_K")" .migrator_sessions)" = 0 ] && break; sleep 1; done
  MID="$(state_of "$DB_K")"; echo "$MID" > "$RUN/k_killed.json"
  LAST_STEP="$(tail -1 "$RUN/upgrade_k/steps.log" | awk '{print $2" "$3}')"   # before the rollback appends
  if rollback "$DB_K" "$RUN/upgrade_k"; then RB_OK=true; else RB_OK=false; fi
  RB="$(state_of "$DB_K")"; echo "$RB" > "$RUN/k_rolled_back.json"
  if upgrade "$DB_K" "$RUN/upgrade_k2"; then UP2=true; else UP2=false; fi
  AFTER_K="$(state_of "$DB_K")"; echo "$AFTER_K" > "$RUN/k_after.json"
  CHECKS_K="$(jq -n --argjson b "$BEFORE_K" --argjson m "$MID" --argjson r "$RB" --argjson a "$AFTER_K" \
      --arg last "$LAST_STEP" --arg want "$HEAD_WANT" \
      --argjson rb "$RB_OK" --argjson up2 "$UP2" \
      --arg rbout "$(grep -c ROLLBACK_NOT_NEEDED "$RUN/upgrade_k.rollback.out" || true)" '
    {killed_in_migrate: ($last == "MIGRATE START"),
     unchanged_after_kill: ($m.counts == $b.counts and $m.schema_head == $b.schema_head
                            and $m.applied_migrations == $b.applied_migrations),
     fence_on_after_kill: ($m.mode == "MAINTENANCE"),
     rollback_not_needed: ($rb and ($rbout|tonumber) > 0), fence_off_after_rollback: ($r.mode == "NORMAL"),
     new_upgrade_ok: $up2, head_after: ($a.schema_head|tostring == $want), counts_after: ($a.counts == $b.counts)}')"
  echo "$CHECKS_K" > "$RUN/k_checks.json"
  if [ "$(echo "$CHECKS_K" | jq 'all(.[]; . == true)')" = true ]; then RESULT_K="PASS"
  else RESULT_K="FAIL"; NOTE_K="checks: $(echo "$CHECKS_K" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
else
  echo "ROLLBACK;" >&7 2>/dev/null || true; exec 7>&- 2>/dev/null || true
  wait "$LOCK_PID" 2>/dev/null || true; LOCK_PID=""
  [ -n "$UPG_PID" ] && { wait "$UPG_PID" 2>/dev/null || true; UPG_PID=""; }
  RESULT_K="NOT_EXECUTED"; NOTE_K="the upgrade did not reach a blocked migration (see $RUN/upgrade_k.out)"
fi
echo "INTERRUPT: $RESULT_K $NOTE_K"

# ---------------------------------------------------------------- 6. QA Worker
ORIGIN=""; VERSION_ID=""; HEALTH=""; REG=""; MCP=""; APP=""; META=""; EVENTS=0; OUTCOMES='{}'
if [ "$MODE" = "--database-only" ]; then
  RESULT_W="NOT_EXECUTED"; NOTE_W="--database-only"
elif [ "$RESULT_U" != "PASS" ]; then
  RESULT_W="NOT_EXECUTED"; NOTE_W="the UPGRADE phase did not pass"
else
  step "6/7 WORKER: deploy $WORKER_NAME from $SHORT against $DB_U"
  export TFAI_DB_NAME="$DB_U" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
  ( cd "$TMP/rel" && "$PY" manage.py tfai_channel_key >/dev/null 2>&1 ) || true   # set once; a re-run keeps it
  ( cd "$TMP/rel" && "$PY" manage.py tfai_channel_key --verify ) | grep -q CHANNEL_KEY_MATCH || die "channel key not recorded"
  CONTRACT="$(cd "$TMP/rel" && "$PY" manage.py tfai_contract)"
  echo "$CONTRACT" | jq -e '.data_class == "SYNTHETIC"' >/dev/null || die "the QA instance is not SYNTHETIC: refusing"
  cd "$TMP/rel/worker"
  npm ci --ignore-scripts --no-audit --no-fund >/dev/null
  KV_ID_FILE="$STATE/kv_id"
  if [ ! -s "$KV_ID_FILE" ]; then
    npx wrangler kv namespace create "OAUTH_KV_QA" 2>&1 | grep -oE '[0-9a-f]{32}' | head -1 > "$KV_ID_FILE"
    [ -s "$KV_ID_FILE" ] || die "KV namespace not created"
  fi
  CFG="$TMP/rel/worker/wrangler.qa.toml"
  jq -r --arg name "$WORKER_NAME" --arg kv "$(cat "$KV_ID_FILE")" '
    "name = \"" + $name + "\"\nmain = \"src/index.js\"\ncompatibility_date = \"2026-11-01\"\ncompatibility_flags = [\"nodejs_compat\"]\nworkers_dev = true\n\n[observability]\nenabled = true\n\n[vars]\nPUBLIC_ORIGIN = \"\"\n" +
    "INSTANCE_UID = \"" + .instance_uid + "\"\nCONTRACT_DIGEST = \"" + .contract_digest + "\"\n" +
    "SCHEMA_HEAD_MIN = \"" + (.schema_head|tostring) + "\"\nSCHEMA_HEAD_MAX = \"" + (.schema_head|tostring) + "\"\n" +
    "DEPLOY_EPOCH = \"" + (.deploy_epoch|tostring) + "\"\nDATA_CLASS = \"SYNTHETIC\"\n\n[[kv_namespaces]]\nbinding = \"OAUTH_KV\"\nid = \"" + $kv + "\"\n"' \
    <<<"$CONTRACT" > "$CFG"
  grep -q "^name = \"$WORKER_NAME\"$" "$CFG" || die "config name check failed"
  cp "$CFG" "$RUN/wrangler.qa.toml"   # no secrets in it
  DEPLOY_OUT="$(npx wrangler deploy --config "$CFG" 2>&1)" || { echo "$DEPLOY_OUT" | tail -20; die "deploy failed"; }
  DB_URL="postgresql://tfai_app:${TFAI_DB_PASSWORD}@${DB_HOST}:${DB_PORT}/${DB_U}?sslmode=require"
  printf '%s' "$DB_URL" | npx wrangler secret put DATABASE_URL --config "$CFG" >/dev/null
  printf '%s' "$TFAI_CHANNEL_KEY" | npx wrangler secret put TFAI_CHANNEL_KEY --config "$CFG" >/dev/null
  printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_ID --config "$CFG" >/dev/null
  printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_SECRET --config "$CFG" >/dev/null
  unset DB_URL
  ORIGIN="$(echo "$DEPLOY_OUT" | grep -oE "https://${WORKER_NAME}\.[a-z0-9-]+\.workers\.dev" | head -1)"
  VERSION_ID="$(echo "$DEPLOY_OUT" | grep -oiE 'Version ID: *[0-9a-f-]+' | grep -oE '[0-9a-f-]{36}' | head -1)"
  [ -n "$ORIGIN" ] || die "deployed, but the workers.dev URL was not found in the output"
  echo "Deployed $WORKER_NAME (version ${VERSION_ID:-unknown})"
  sleep 10
  TAIL="$RUN/tail.jsonl"; : > "$TAIL"
  npx wrangler tail "$WORKER_NAME" --format json > "$TAIL" 2>/dev/null &
  TAIL_PID=$!
  sleep 12
  C="curl -s --max-time 20"
  HEALTH="$($C "$ORIGIN/healthz" || true)"
  REG="$($C -o /dev/null -w '%{http_code}' -X POST "$ORIGIN/register" -H 'content-type: application/json' \
    -d '{"client_name":"tfai-qa-probe","redirect_uris":["https://example.invalid/cb"],"token_endpoint_auth_method":"none"}' || true)"
  MCP="$($C -o /dev/null -w '%{http_code}' -X POST "$ORIGIN/mcp" -H 'content-type: application/json' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' || true)"
  # Signed out, every /app page is the sign-in page with status 200 (H-2 §13; worker/test/worker.test.mjs "signed out:
  # a sign-in link only, strict headers, no cookie"): the check is the content, not the status code.
  APP="$($C -o "$RUN/app_status.html" -D "$RUN/app_status.headers" -w '%{http_code}' "$ORIGIN/app/status" || true)"
  APP_SIGNIN="$(grep -c 'href="/app/signin"' "$RUN/app_status.html" 2>/dev/null || true)"
  APP_STATUS_TEXT="$(grep -c 'Daily Log' "$RUN/app_status.html" 2>/dev/null || true)"
  APP_COOKIE="$(grep -ci '^set-cookie:' "$RUN/app_status.headers" 2>/dev/null || true)"
  META="$($C -o /dev/null -w '%{http_code}' "$ORIGIN/.well-known/oauth-authorization-server" || true)"
  for i in $(seq 1 10); do
    $C -o /dev/null "$ORIGIN/healthz?n=$i" || true; $C -o /dev/null -X POST "$ORIGIN/mcp" -d '{}' || true
    $C -o /dev/null "$ORIGIN/.well-known/oauth-authorization-server" || true; sleep 0.5
  done
  sleep 15
  kill "$TAIL_PID" 2>/dev/null || true; wait "$TAIL_PID" 2>/dev/null || true
  OUTCOMES="$(jq -sc '[.[] | select(type=="object" and .outcome) | .outcome] | group_by(.) | map({(.[0]): length}) | add // {}' "$TAIL" 2>/dev/null || echo '{}')"
  EVENTS="$(jq -s '[.[] | select(type=="object" and .outcome)] | length' "$TAIL" 2>/dev/null || echo 0)"
  CHECKS_W="$(jq -n --arg h "$HEALTH" --arg want "$HEAD_WANT" --arg reg "$REG" --arg mcp "$MCP" --arg app "$APP" \
      --arg app_signin "${APP_SIGNIN:-0}" --arg app_text "${APP_STATUS_TEXT:-0}" --arg app_cookie "${APP_COOKIE:-0}" \
      --arg meta "$META" --argjson out "$OUTCOMES" --argjson ev "$EVENTS" '
    ($h | fromjson? // {}) as $hj |
    {healthz_ok: ($hj.ok == true), healthz_schema_head: ($hj.schema_head|tostring == $want),
     healthz_bindings_ok: ($hj.bindings_ok == true), healthz_synthetic: ($hj.data_class == "SYNTHETIC"),
     register_201: ($reg == "201"), mcp_unauthenticated_401: ($mcp == "401"),
     app_unauthenticated_signin_only: ($app == "200" and ($app_signin|tonumber) > 0 and ($app_text|tonumber) == 0
       and ($app_cookie|tonumber) == 0), oauth_metadata_200: ($meta == "200"),
     tail_events_seen: ($ev > 0), no_exceeded_cpu: (($out.exceededCpu // 0) == 0)}')"
  echo "$CHECKS_W" > "$RUN/w_checks.json"
  cd "$REPO"
  if [ "$(echo "$CHECKS_W" | jq 'all(.[]; . == true)')" = true ]; then RESULT_W="PASS"
  else RESULT_W="FAIL"; NOTE_W="checks: $(echo "$CHECKS_W" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
fi
echo "WORKER: $RESULT_W $NOTE_W"

# ---------------------------------------------------------------- 7. summary (no secrets, no hosts)
cd "$REPO"
RESULT_JSON="$(jq -nc --arg run "$RUN_ID" --arg commit "$FULL" --arg r0 "$R0_SHA" --arg want "$HEAD_WANT" \
  --arg du "$DB_U" --arg dk "$DB_K" --arg ru "$RESULT_U" --arg rk "$RESULT_K" --arg rw "$RESULT_W" \
  --arg nu "$NOTE_U" --arg nk "$NOTE_K" --arg nw "$NOTE_W" --arg ver "${VERSION_ID:-}" --argjson ev "$EVENTS" \
  --argjson out "$OUTCOMES" --arg psql "$(psql --version)" --arg py "$("$PY" -V 2>&1)" \
  --arg node "$(node -v 2>/dev/null || echo none)" --arg wr "$(npx wrangler --version 2>/dev/null | tail -1 || echo none)" '
  {format: "tfai-qa-run/1", run_id: $run, commit: $commit, r0_commit: $r0, schema_head_expected: ($want|tonumber),
   databases: {upgrade: $du, interrupt: $dk},
   results: {UPGRADE_MIGRATION: $ru, INTERRUPTION_RECOVERY: $rk, QA_DEPLOYMENT: $rw},
   notes: {upgrade: $nu, interrupt: $nk, worker: $nw},
   worker: {name: "taxfinanceai-qa", version_id: $ver, tail_events: $ev, outcomes: $out},
   tools: {psql: $psql, python: $py, node: $node, wrangler: $wr}}')"
for f in u_checks k_checks w_checks; do
  [ -f "$RUN/$f.json" ] && RESULT_JSON="$(echo "$RESULT_JSON" | jq -c --slurpfile c "$RUN/$f.json" --arg k "$f" '.checks[$k] = $c[0]')"
done
echo "$RESULT_JSON" > "$RUN/qa_result.json"
step "7/7 SUMMARY (paste everything between the lines into the project thread)"
echo "-----8<-----"
echo "TFAI-QA-RUN-SUMMARY v1"
echo "$RESULT_JSON"
echo "-----8<-----"
[ -n "$ORIGIN" ] && echo "QA Worker URL (keep it out of Git): $ORIGIN"
echo "Run files: $RUN (no secrets). No secret of this run was kept: its passwords and keys ended with it."
[ "$RESULT_U" = PASS ] && [ "$RESULT_K" = PASS ] && { [ "$RESULT_W" = PASS ] || [ "$MODE" = "--database-only" ]; }
