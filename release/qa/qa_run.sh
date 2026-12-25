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
#   6 BACKUP     WP-09a increment E (OPS-009): the INTERRUPT database, recovered and upgraded, is the source; a second
#                company written through the release's contract; a test OpenPGP key pair made on this workstation and
#                registered; one backup agent; two nights of the local K4 stand-in (`tfai_bk local-cycle`) through the
#                tfai_backup login into a local folder laid out like the Owner's Drive: night 1 materializes, fetches
#                and completes one set, night 2 re-verifies and releases it and finds nothing changed; the agent is
#                then revoked. Time, staging size and the egress estimate are measured
#   7 RESTORE    (OPS-015) a fresh database tfai_qa_<commit>_r<time> with the release installed; `tfai_recover
#                verify-company` restores the set into it as tfai_migrator and compares every company of the set
#                with its digest on the source; time and the QA project's storage measured against its limit
#   8 WORKER     the commit's Worker deployed as "taxfinanceai-qa" (own KV namespace and secrets, among them the
#                backup module's BACKUP_DATABASE_URL on the tfai_backup login) against the UPGRADE database; /healthz
#                (schema head, binding, data class), registration, unauthenticated /mcp and /app, an unsigned backup
#                agent request refused by K3, OAuth metadata; `wrangler tail` outcomes (any exceededCpu fails)
#   9 K4         with --k4 only (WP-09a increment C, the Owner's real-Drive step): a test OpenPGP key pair kept in
#                ~/.tfai-qa/k4/<run>/ (synthetic; secret.asc for the restore drill), registered as the backup key of the
#                UPGRADE database; one backup agent with backup authority; its registration code written once to
#                ~/.tfai-qa/k4/registration_code (mode 600, never printed). Then docs/runbook/TFAI_K4_Backup_Setup.md
#   9 INTAKE     with --intake only (WP-02 increment D, the Owner's real-Drive step; TFAI-DEC-R1A-002), on the UPGRADE
#                database while this run's passwords are in memory: a synthetic QA compliance record that names the path
#                AGENT_INTAKE (the others UNRESOLVED); a second synthetic company; one intake agent without backup
#                authority, bound to both companies, its registration code written once to
#                ~/.tfai-qa/intake/registration_code (mode 600, never printed). The script then waits while the Owner
#                sets up the Apps Script project and the Drive folders (docs/runbook/TFAI_K4_Intake_Setup.md), reads the
#                four folder ids, asks for the roots and three intake requests through tfai_api_call as the Owner, and
#                sends each request's wake-up as the Worker would (K3's signed body from tfai_bk.intake_wake on the
#                tfai_backup login, POSTed to the agent's web app; the QA Worker has no Google sign-in, so its own Process
#                Inbox button cannot be used). It reads what the agent did (counts and codes only) and revokes the agent
#  10 SUMMARY    one block to paste into the project thread
# --k4-check reads what that agent did (runs, sets, refusals; no hash, key or Drive identifier) and prints its own
# summary block; --k4-revoke revokes the agent (its refusal is then checked with --k4-check). Both use the database
# and agent named in ~/.tfai-qa/k4/current.env and skip phases 4 to 9.
# ROLES: the UPGRADE and INTERRUPT upgrades pass the pasted owner URL as TFAI_PG_ADMIN_URL, so release/upgrade.sh
# creates the WP-09a backup roles (tfai_bk_owner, tfai_backup) on the QA project the first time (Neon's owner role has
# CREATEROLE and BYPASSRLS), with this run's tfai_backup password.
# PASSWORDS (R1A-REV-003): no password is an argument of any program this script starts. The owner URL's password is
# split off as soon as the URL is read; psql, the release scripts and the seed tool get it as PGPASSWORD in their own
# environment, with the URL without it. The role passwords reach psql through its environment (\getenv) and the
# Worker's secrets reach wrangler on its standard input. R0's frozen install script, which gives psql the role
# passwords as -v switches, is replayed with \getenv instead (r0_install).
# ARCHIVE (ISSUE-0027, WP-09a A9): with age installed, the UPGRADE phase runs release/upgrade.sh with its BACKUP step:
# R0's pre-upgrade archive is taken through the Operator's own tfai_migrator login (no superuser, no BYPASSRLS; the
# backup reads through tfai_bk_owner) to a synthetic age identity made per run in ~/.tfai-qa/archive/<run>/, and
# verified. Without age the phase skips it (TFAI_UPGRADE_BACKUP=QA_NO_BACKUP, allowed only for SYNTHETIC tfai_qa_*
# databases) and the summary says NOT_EXECUTED. The INTERRUPT phase always skips it (its kill is timed on the
# migration). Not run on Neon: R0's rollback by restore (it needs session_replication_role, which Neon does not grant;
# builder-tested on the local cluster); phases 6 and 7 run WP-09a's backup and restore on Neon instead.
#
# Usage, from your taxfinanceai checkout in WSL (README):
#   bash release/qa/qa_run.sh <commit> [--database-only | --k4 | --k4-check | --k4-revoke | --intake |
#                                       --rollback-rehearsal [--from <deployed commit>]]
# --rollback-rehearsal (REL-R1-REV-006; release/R1/TFAI_R1_Deployment_Plan.md R-2): run it with the owner URL of a QA
# CHILD branch made for it (never the QA root branch: the branch is restored). Phases 1 to 3, then: an R0 world of data
# class SYNTHETIC; release/upgrade.sh with its archive, TFAI_UPGRADE_EXPECT_COMPANIES=1 and
# TFAI_UPGRADE_RESTORE_POINT=rr-pre-<time>, which waits under the fence while the Owner creates that retained branch from
# the rehearsal branch and types its name (REL-R1-VER-004), and stops if anything changed meanwhile; the restored R0 is
# fenced, and R0's tfai_maintenance --off turns the fence off; a pause while the Owner restores the branch
# from rr-pre-<time> at its head with the Neon CLI (no use of the history window); then the restored database must equal
# the R0 world (state, counts, schema head 4, mode NORMAL), keep its R0 binding (instance uid, contract digest, epoch), take an R0 tool call
# through tfai_api_call with the Owner's bound connection, and serve the R0 Worker (tag v0.1.0-phase1, deployed as
# the QA Worker with that binding): /healthz schema head 4 with bindings_ok; last, a pause while the Owner adds a
# compute to the preserved branch rr-upgraded-<time> that the restore made, whose host is pasted: the upgraded database
# must be there, preserved, at the release's schema head. Phases 5 to 9 are skipped.
# With --from <deployed commit> the rehearsal starts where production is after its first upgrade: the R0 world is first
# upgraded to that commit with that commit's own release/upgrade.sh, and that installation takes R0's place in all of
# the above (its state, its schema head, its commands, its Worker). "The base release" below is R0 or that commit.
# It then gets what production has (REL-R1-UPD-007), with the base release's own commands and synthetic values: a backup
# key, a backup agent with one complete backup set, an intake agent and a compliance decision. Every row of that set-up
# must be the same after the upgrade and after the restore, and a backup night must run with the release's code on the
# upgraded database and with the base release's code on the restored one (qa_seed.py setup; tfai_bk local-cycle).
# In both forms the QA Worker goes the way of the production Worker: the base release's Worker is deployed and healthy
# before the upgrade, the release's Worker is deployed and healthy on the upgraded database; then, in the order of the
# plan's R-2, `wrangler rollback` puts the noted base version back, the branch is restored and the fence turned off.
# Requirements: git, psql 16 or 17, the Python 3.12 venv of this repository (.venv of this tree or of the main
# checkout, or TFAI_PYTHON), curl, jq, gpg (the test keys of BACKUP and K4); age for the UPGRADE phase's archive
# (sudo apt-get install -y age; without it that archive is NOT_EXECUTED); for the Worker phase Node 22 with npx and
# wrangler logged in.
# State: ~/.tfai-qa (mode 700): kv_id, runs/<run>/ (logs and JSON results, no secrets), backup/<run>/ (the BACKUP
# phase's synthetic test key pair and its local Drive folder; the agent's registration code only until the agent is
# revoked at the end of the phase), archive/<run>/ (the UPGRADE phase's synthetic age identity), k4/ (current.env, the
# registration code until revoked, the per-run test key pairs). No password or connection string is kept in a file
# (WP00-REV-003): each run generates its own and they end with it.
set -euo pipefail
# An owner URL given in the environment (TFAI_QA_OWNER_URL, the tests' way) holds its password: it is taken into this
# shell's own variable and removed from the environment before any program starts, so no child inherits it.
OWNER_URL="${TFAI_QA_OWNER_URL:-}"; unset TFAI_QA_OWNER_URL
# npx never stops to ask before fetching wrangler: its prompt would be hidden by the redirections below.
export npm_config_yes=true

WORKER_NAME="taxfinanceai-qa"
R0_TAG="v0.1.0-phase1"
STATE="${TFAI_QA_STATE:-$HOME/.tfai-qa}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }
wait_healthz() {  # ORIGIN HEAD -> the last /healthz answer. A new Worker version can be a while behind its deploy: the
  # version before it still answers, with ok true. So wait (at most 120 s) for the schema head of the version just
  # deployed; the checks judge whatever answer came last.
  local h="" i
  for i in $(seq 1 24); do
    h="$(curl -s --max-time 20 "$1/healthz" || true)"
    if echo "$h" | jq -e --arg w "$2" '.ok == true and (.schema_head|tostring) == $w' >/dev/null 2>&1; then break; fi
    sleep 5
  done
  echo "$h"
}
agent_probe() {  # ORIGIN FILE -> the last HTTP status; the body goes to FILE. An unsigned backup agent request. The backup
  # secret is set last, seconds before the checks, so a first answer can still be 503 E-UNAVAILABLE (run 20261223T130737Z).
  # So wait (at most 60 s) while it is that one; the checks judge whatever answer came last.
  local s="" i
  for i in $(seq 1 12); do
    [ "$i" -eq 1 ] || sleep 5
    s="$(curl -s --max-time 20 -o "$2" -w '%{http_code}' -X POST "$1/agent/v1/agent_backup_manifest" \
      -H 'content-type: application/json' -d '{"set_id":null}' || true)"
    if [ "$s" != 503 ]; then break; fi
    echo "backup agent probe $i: 503" >&2
  done
  echo "$s"
}

COMMIT="${1:-}"; MODE="${2:-}"
[ -n "$COMMIT" ] || die "usage: bash release/qa/qa_run.sh <commit> [--database-only | --k4 | --k4-check | --k4-revoke | --intake | --rollback-rehearsal [--from <deployed commit>]]"
case "$MODE" in ""|--database-only|--k4|--k4-check|--k4-revoke|--intake|--rollback-rehearsal) ;; *) die "unknown option $MODE";; esac
FROM=""
if [ "$MODE" = "--rollback-rehearsal" ] && [ "${3:-}" = "--from" ]; then
  FROM="${4:-}"; [ -n "$FROM" ] || die "--from needs the deployed commit"
  [ -z "${5:-}" ] || die "nothing may follow --from <deployed commit> (got $5)"
else
  [ -z "${3:-}" ] || die "one option at most (got $MODE and $3)"
fi
if { [ "$MODE" = "--k4-check" ] || [ "$MODE" = "--k4-revoke" ]; } && [ ! -f "$STATE/k4/current.env" ]; then
  die "no K4 preparation in $STATE/k4/current.env: run qa_run.sh <commit> --k4 first"
fi

# ---------------------------------------------------------------- 1. precheck
step "1/10 Precheck"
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
case "$PY" in /*) ;; *) PY="$PWD/$PY" ;; esac   # a relative TFAI_PYTHON: later steps run it from other directories
"$PY" -c 'import psycopg, django' 2>/dev/null || die "the venv lacks psycopg/django (pip install --require-hashes -r requirements.lock)"
case "$MODE" in   # the BACKUP phase (every run but --k4-check and --k4-revoke) and K4 make test OpenPGP keys
  --k4-check|--k4-revoke) ;;
  *) command -v gpg >/dev/null || die "missing tool: gpg (sudo apt-get install -y gnupg)";;
esac
if [ "$MODE" = "--rollback-rehearsal" ]; then   # its archive (upgrade.sh BACKUP) and its R0 Worker
  command -v age >/dev/null && command -v age-keygen >/dev/null || die "missing tool: age (sudo apt-get install -y age)"
fi
if [ -z "$MODE" ] || [ "$MODE" = "--k4" ] || [ "$MODE" = "--intake" ] || [ "$MODE" = "--rollback-rehearsal" ]; then
  command -v npx >/dev/null || die "missing tool: npx (Node 22)"
  npx wrangler whoami >/dev/null 2>&1 || die "wrangler is not logged in: run npx wrangler login"
fi
mkdir -p "$STATE/runs" && chmod 700 "$STATE"
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)"
RUN="$STATE/runs/$RUN_ID"; mkdir -p "$RUN"
echo "run directory: $RUN"

# ---------------------------------------------------------------- 2. QA project guard
step "2/10 QA project URL"
if [ -z "$OWNER_URL" ]; then
  read -rsp "Paste the QA project owner URL (Neon Console > tfai-stage3-qa-synthetic > Connect, database neondb, pooling OFF): " OWNER_URL; echo
fi
[ -n "$OWNER_URL" ] || die "empty URL"
# The input is hidden, so a paste can arrive as the Console's psql line, quoted, with an env-name prefix, or twice.
# Normalize what is unambiguous; stop on the rest without printing the URL.
# R1A-REV-003: no password goes on a command line, where every local user can read it (ps, /proc/<pid>/cmdline). The
# URL reaches the normalizer in its environment; the normalizer splits the password off. From here on OWNER_URL holds
# no password and OWNER_PW (a variable of this shell, never exported) holds it; psql and the other programs get it as
# PGPASSWORD in their own environment only (opsql and the steps below).
QA_SPLIT="$(QA_URL_IN="$OWNER_URL" "$PY" - <<'PY'
import os, re, sys, urllib.parse as u
s = os.environ["QA_URL_IN"].strip()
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
password = u.unquote(p.password or "")
if re.search(r"[\r\n]", password):
    stop("the URL's password holds a line break: paste the Console's connection string")
userinfo, at, host = p.netloc.rpartition("@")
print(password)
print(u.urlunsplit(p._replace(netloc=userinfo.partition(":")[0] + at + host, query=u.urlencode(pairs, safe=":/"))))
PY
)" || die "the pasted URL was not used (nothing changed)"
OWNER_PW="${QA_SPLIT%%$'\n'*}"; OWNER_URL="${QA_SPLIT#*$'\n'}"; unset QA_SPLIT
case "$OWNER_URL" in *-pooler.*) die "use the direct URL (connection pooling OFF)";; esac
export PGSSLMODE="${PGSSLMODE:-require}" PGCONNECT_TIMEOUT=20
opsql() { PGPASSWORD="$OWNER_PW" psql "$@"; }   # psql as the QA project owner: URL $1 without password, then arguments
urlpart() { QA_URL_IN="$OWNER_URL" "$PY" - "$1" "${2:-}" <<'PY'
import os, sys, urllib.parse as u
p = u.urlsplit(os.environ["QA_URL_IN"])
what, db = sys.argv[1], sys.argv[2]
print({"host": p.hostname or "", "port": str(p.port or 5432), "db": p.path.lstrip("/"),
       "url": u.urlunsplit(p._replace(path="/" + db))}[what])
PY
}
[ "$(urlpart db)" = "neondb" ] || die "the URL must name the database neondb"
MARK="$(opsql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tablename IN ('test_key','backup_chunk')")" \
  || die "cannot connect with this URL"
[ "$MARK" = "2" ] || die "neondb lacks the Stage 3 QA markers (test_key, backup_chunk): not the QA project; nothing changed"
[ "$(opsql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE tablename='tfai_company'")" = "0" ] \
  || die "neondb holds TaxFinanceAI tables: refusing; nothing changed"
DB_HOST="$(urlpart host)"; DB_PORT="$(urlpart port)"
echo "QA project confirmed (marker tables present, no product tables in neondb)."

# ---------------------------------------------------------------- 3. release trees
step "3/10 Release trees"
git -C "$REPO" fetch -q origin "refs/tags/$R0_TAG:refs/tags/$R0_TAG" 2>/dev/null || true
git -C "$REPO" rev-parse -q --verify "refs/tags/$R0_TAG^{commit}" >/dev/null || die "tag $R0_TAG not found"
FULL="$(git -C "$REPO" rev-parse -q --verify "$COMMIT^{commit}")" || die "commit $COMMIT is not in this clone (git fetch origin <branch>)"
SHORT="${FULL:0:7}"
TMP="$(mktemp -d /tmp/tfai-qa.XXXXXX)"
LOCK_PID=""; UPG_PID=""; GH=""; TAIL_PID=""
cleanup() {
  [ -n "$UPG_PID" ] && kill -KILL -- "-$UPG_PID" 2>/dev/null || true
  [ -n "$LOCK_PID" ] && kill "$LOCK_PID" 2>/dev/null || true
  [ -n "$TAIL_PID" ] && kill -TERM -- "-$TAIL_PID" 2>/dev/null || true
  git -C "$REPO" worktree remove --force "$TMP/r0" >/dev/null 2>&1 || true
  git -C "$REPO" worktree remove --force "$TMP/rel" >/dev/null 2>&1 || true
  git -C "$REPO" worktree remove --force "$TMP/base" >/dev/null 2>&1 || true
  rm -rf "$TMP"
  if [ -n "$GH" ]; then GNUPGHOME="$GH" gpgconf --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$GH"; fi
}
trap cleanup EXIT
git -C "$REPO" worktree add -q --detach "$TMP/r0" "$R0_TAG"
git -C "$REPO" worktree add -q --detach "$TMP/rel" "$FULL"
R0_SHA="$(git -C "$TMP/r0" rev-parse HEAD)"
# WP-09a: once the QA project holds the backup roles, R0's role bootstrap refuses them; the R0 worlds are created with
# this release's 00_roles.sql, which may differ from R0's only by that allowance (checked byte for byte)
"$PY" "$TMP/rel/tools/r0_roles.py" --r0 "$TMP/r0" --release "$TMP/rel" >/dev/null || die "R0 role script check failed"
HEAD_WANT="$(sed -n 's/^SCHEMA_HEAD_MAX *= *"\{0,1\}\([0-9]*\)"\{0,1\}.*/\1/p' "$TMP/rel/worker/wrangler.toml" | head -1)"
[ -x "$TMP/rel/release/upgrade.sh" ] || [ -f "$TMP/rel/release/upgrade.sh" ] || die "commit $SHORT has no release/upgrade.sh"
echo "R0 $R0_TAG at ${R0_SHA:0:7}; release commit $SHORT (schema head $HEAD_WANT)"
BASE_DIR="$TMP/r0"; BASE_NAME="R0 ($R0_TAG)"; BASE_HEAD=4   # the base release of the rollback rehearsal
if [ -n "$FROM" ]; then
  FROM_FULL="$(git -C "$REPO" rev-parse -q --verify "$FROM^{commit}")" || die "commit $FROM is not in this clone"
  [ "$FROM_FULL" != "$FULL" ] && git -C "$REPO" merge-base --is-ancestor "$FROM_FULL" "$FULL" \
    || die "$FROM is not an earlier commit of $SHORT"
  git -C "$REPO" worktree add -q --detach "$TMP/base" "$FROM_FULL"
  BASE_DIR="$TMP/base"; BASE_NAME="${FROM_FULL:0:7}"
  BASE_HEAD="$(sed -n 's/^SCHEMA_HEAD_MAX *= *"\{0,1\}\([0-9]*\)"\{0,1\}.*/\1/p' "$BASE_DIR/worker/wrangler.toml" | head -1)"
  [ -f "$BASE_DIR/release/upgrade.sh" ] && [ -n "$BASE_HEAD" ] && [ "$BASE_HEAD" -lt "$HEAD_WANT" ] \
    || die "commit $FROM has no release/upgrade.sh or no schema head below $HEAD_WANT"
  echo "base release $BASE_NAME (schema head $BASE_HEAD)"
fi

# ---------------------------------------------------------------- secrets of this run (WP00-REV-003)
# No password, key or connection string is kept in a file. Every secret is generated for this run and held in this
# process's environment only; it ends with the run. The QA roles are shared by the QA databases and R0's install never
# ALTERs an existing role, so the roles get this run's passwords here, through the owner URL. psql reads each password
# from this run's environment (\getenv), so no password is on a command line. The server receives it in plain text:
# Neon accepts no other form ("Hashed passwords are not supported", https://neon.com/docs/manage/roles; the SCRAM-SHA-256
# verifiers that an earlier version sent were refused), checks its strength, and may keep the statement in the QA
# project's pg_stat_statements. These passwords are synthetic and are replaced by the next run. The new databases are
# bootstrapped, and the Worker gets its secrets, with this run's values. The password file that earlier versions of
# this script kept is removed. A Worker left from an earlier run cannot reach the database after this
# (its DATABASE_URL holds the old password) until a run with the WORKER phase deploys it again.
umask 077
if [ -e "$STATE/secrets.env" ]; then
  rm -f -- "$STATE/secrets.env" || die "cannot remove $STATE/secrets.env"
  echo "Removed $STATE/secrets.env: earlier versions of this script kept the QA passwords there (WP00-REV-003)."
fi
rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
TFAI_OPERATOR_DB_PASSWORD="$(rnd)"; TFAI_DB_PASSWORD="$(rnd)"; TFAI_SECRET_KEY="$(rnd)"; TFAI_QA_OWNER_PASSWORD="$(rnd)"
TFAI_CHANNEL_KEY="$("$PY" -c 'import secrets;print(secrets.token_hex(32))')"
# WP-09a: the tfai_backup login (the ROLES step creates it with this run's password the first time; later runs give it
# their own password below, as for the other roles)
TFAI_BACKUP_DB_PASSWORD="$(rnd)"
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_SECRET_KEY TFAI_CHANNEL_KEY TFAI_QA_OWNER_PASSWORD TFAI_BACKUP_DB_PASSWORD
# --k4-check and --k4-revoke leave the logins of the QA Worker (tfai_app, tfai_backup) as they are: the Worker that the
# agent K4 calls between nights keeps reaching its database. They need only the Operator's login (agent-revoke).
case "$MODE" in --k4-check|--k4-revoke) QA_WORKER_LOGINS=no ;; *) QA_WORKER_LOGINS=yes ;; esac
# On a refusal only psql's error lines are shown, with this run's passwords, every quoted literal, the database host
# and IP addresses masked (psql echoes no statement).
if ! QA_ERR="$(QA_WORKER_LOGINS="$QA_WORKER_LOGINS" opsql "$OWNER_URL" -XAtq -v ON_ERROR_STOP=1 2>&1 >/dev/null <<'SQL'
\getenv migrator TFAI_OPERATOR_DB_PASSWORD
\getenv app TFAI_DB_PASSWORD
\getenv backup TFAI_BACKUP_DB_PASSWORD
\getenv worker QA_WORKER_LOGINS
SELECT format('ALTER ROLE tfai_migrator PASSWORD %L', :'migrator') WHERE EXISTS (SELECT FROM pg_roles WHERE rolname = 'tfai_migrator') \gexec
SELECT format('ALTER ROLE tfai_app PASSWORD %L', :'app') WHERE :'worker' = 'yes' AND EXISTS (SELECT FROM pg_roles WHERE rolname = 'tfai_app') \gexec
SELECT format('ALTER ROLE tfai_backup PASSWORD %L', :'backup') WHERE :'worker' = 'yes' AND EXISTS (SELECT FROM pg_roles WHERE rolname = 'tfai_backup') \gexec
SQL
)"; then
  for QA_PW in "$TFAI_OPERATOR_DB_PASSWORD" "$TFAI_DB_PASSWORD" "$TFAI_BACKUP_DB_PASSWORD" "$OWNER_PW" "$DB_HOST"; do
    QA_ERR="${QA_ERR//"$QA_PW"/***}"
  done
  { printf '%s\n' "$QA_ERR" | grep -iE 'error|fatal' | sed -E "s/'[^']*'/'***'/g; s/[0-9]+(\.[0-9]+){3}/***/g" | head -5 >&2; } || true
  die "cannot give the QA roles this run's passwords"
fi
unset QA_ERR QA_PW
# upgrade.sh requires a backup recipient and identity; with QA_NO_BACKUP they are not used (no age needed)
AGE_PUB="unused-qa-no-backup"; AGE_KEY="/dev/null"
export TFAI_PYTHON="$PY" TFAI_DB_HOST="$DB_HOST" TFAI_DB_PORT="$DB_PORT" TFAI_PG_SUPER_URL="$OWNER_URL"
export TFAI_BACKUP_RECIPIENT="$AGE_PUB" TFAI_BACKUP_IDENTITY="$AGE_KEY"
# REL-R1-REV-008: upgrade.sh checks the production Worker configuration at PREFLIGHT; the QA databases (tfai_qa_*) skip
# it, as the QA Worker is configured by this script's WORKER phase
export TFAI_UPGRADE_WORKER_CONFIG=QA_SKIP
STAMP="$(date -u +%m%d%H%M)"

# R1A-REV-003: R0's ops/install_local.sh (tag v0.1.0-phase1, frozen) gives psql the two role passwords as -v switches,
# on its command line. Its three steps run here instead, unchanged but for that: psql runs the roles script (this
# release's 00_roles.sql, written into the R0 tree above) with the passwords read from its environment (\getenv) and
# the owner's password as PGPASSWORD; then R0's own manage.py check and migrate. The R0 script is checked byte for
# byte first, so a different R0 script stops the run.
R0_INSTALL_SHA256="07a0c71ed9698940fecdf56a1d25dce8c74e0bf7ca3f7af20d5622cfc2a3fab0"
r0_install() {  # DB -> R0's installation of DB, as R0's ops/install_local.sh makes it
  [ "$(sha256sum < "$TMP/r0/ops/install_local.sh" | cut -d' ' -f1)" = "$R0_INSTALL_SHA256" ] \
    || { echo "E-R0-INSTALL: R0's ops/install_local.sh is not the one this script replays" >&2; return 1; }
  # Called as a condition, where set -e does not apply: each step is checked.
  ( cd "$TMP/r0" || exit 1; export TFAI_DB_NAME="$1"
    opsql "$OWNER_URL" -X -q -v ON_ERROR_STOP=1 -v dbname="$1" <<'SQL' || exit 1
\getenv migrator_password TFAI_OPERATOR_DB_PASSWORD
\getenv app_password TFAI_DB_PASSWORD
\i ops/db/00_roles.sql
SQL
    export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
    "$PY" manage.py check --fail-level WARNING || exit 1
    "$PY" manage.py migrate --database operator --noinput || exit 1
    echo "INSTALL_OK db=$1" )
}
r0_world() {  # LABEL DB -> R0 installed, bootstrapped, one Google-style identity bound, synthetic company
  local label="$1" db="$2" email="qa-owner-$1@synthetic.invalid" pwf out
  r0_install "$db" > "$RUN/install_$label.log" 2>&1 \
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
state_of() { TFAI_QA_DB_URL="$(urlpart url "$1")" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" state; }
jget() { echo "$1" | jq -r "$2"; }
upgrade() {  # DB DIR -> runs the release's upgrade.sh, output in DIR.out (BACKUP skipped: upgrade.md P-5)
  ( cd "$TMP/rel" && TFAI_DB_NAME="$1" TFAI_BACKUP_DB_URL="$(urlpart url "$1")" TFAI_UPGRADE_DIR="$2" \
    TFAI_PG_ADMIN_URL="$OWNER_URL" PGPASSWORD="$OWNER_PW" TFAI_UPGRADE_BACKUP=QA_NO_BACKUP bash release/upgrade.sh ) \
    > "$2.out" 2>&1
}
upgrade_archived() {  # DB DIR -> upgrade.sh with its BACKUP step: the archive through the Operator login (ISSUE-0027)
  ( cd "$TMP/rel" && TFAI_DB_NAME="$1" TFAI_UPGRADE_DIR="$2" TFAI_PG_ADMIN_URL="$OWNER_URL" PGPASSWORD="$OWNER_PW" \
    TFAI_BACKUP_DB_URL="host=$DB_HOST port=$DB_PORT dbname=$1 user=tfai_migrator password=$TFAI_OPERATOR_DB_PASSWORD" \
    TFAI_BACKUP_RECIPIENT="$ARCH_PUB" TFAI_BACKUP_IDENTITY="$ARCH_DIR/age.key" bash release/upgrade.sh ) > "$2.out" 2>&1
}
rollback() {
  ( cd "$TMP/rel" && TFAI_DB_NAME="$1" TFAI_BACKUP_DB_URL="$(urlpart url "$1")" TFAI_UPGRADE_DIR="$2" \
    PGPASSWORD="$OWNER_PW" bash release/rollback.sh ) > "$2.rollback.out" 2>&1
}
test_key() {  # DIR NAME EMAIL -> DIR/public.asc and DIR/secret.asc, a synthetic OpenPGP test pair (RSA 3072: pgcrypto
  # cannot encrypt to gpg's default ECC keys, tests/test_wp09a_backup.py). A short GnuPG home: the gpg-agent socket path
  # must stay under 108 bytes; the pair is kept in DIR as files
  GH="$(mktemp -d /tmp/tfai-k4.XXXXXX)"
  printf '%s\n' '%no-protection' 'Key-Type: RSA' 'Key-Length: 3072' 'Subkey-Type: RSA' 'Subkey-Length: 3072' \
    "Name-Real: $2" "Name-Email: $3" 'Expire-Date: 90d' '%commit' > "$1/key.spec"
  GNUPGHOME="$GH" gpg --batch --quiet --gen-key "$1/key.spec" > "$1/gpg.log" 2>&1 || return 1
  GNUPGHOME="$GH" gpg --batch --armor --export > "$1/public.asc" || return 1
  GNUPGHOME="$GH" gpg --batch --armor --export-secret-keys > "$1/secret.asc" || return 1   # synthetic
  GNUPGHOME="$GH" gpgconf --kill gpg-agent >/dev/null 2>&1 || true
  rm -rf "$GH"; GH=""
}
codes() { { grep -oE 'E-[A-Z0-9]+(-[A-Z0-9]+)*' "$1" || true; } | head -1; }   # an error code only: no host, no URL
ms_since() { echo $(( ($(date +%s%N) - $1) / 1000000 )); }
ARCHIVE_U="NOT_RUN"; ARCH_DIR=""; ARCH_FIG='{}'
RESULT_U="NOT_RUN"; RESULT_K="NOT_RUN"; RESULT_W="NOT_RUN"; RESULT_4="NOT_RUN"; NOTE_U=""; NOTE_K=""; NOTE_W=""; NOTE_4=""
RESULT_B="NOT_RUN"; RESULT_R="NOT_RUN"; NOTE_B=""; NOTE_R=""
RESULT_I="NOT_RUN"; NOTE_I=""; IN_AGENT=""; I_FIG='{}'
K4_DIR="$STATE/k4"; IN_DIR="$STATE/intake"

# ---------------------------------------------------------------- --k4-check and --k4-revoke (phases 4 to 7 skipped)
if [ "$MODE" = "--k4-check" ] || [ "$MODE" = "--k4-revoke" ]; then
  K4_DB="$(sed -n 's/^K4_DB=//p' "$K4_DIR/current.env")"; K4_AGENT="$(sed -n 's/^K4_AGENT=//p' "$K4_DIR/current.env")"
  K4_COMMIT="$(sed -n 's/^K4_COMMIT=//p' "$K4_DIR/current.env")"
  [[ "$K4_DB" =~ ^tfai_qa_[a-z0-9_]{1,40}$ ]] && [[ "$K4_AGENT" =~ ^[0-9a-f-]{36}$ ]] || die "$K4_DIR/current.env is not valid"
  if [ "$MODE" = "--k4-revoke" ]; then
    step "4/4 K4 REVOKE: the backup agent of $K4_DB"
    ( cd "$TMP/rel" && TFAI_DB_NAME="$K4_DB" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator \
      "$PY" manage.py tfai_bk agent-revoke --agent "$K4_AGENT" ) > "$RUN/k4_revoke.out" 2>&1 \
      || { tail -3 "$RUN/k4_revoke.out" >&2; die "agent-revoke failed (log $RUN/k4_revoke.out)"; }
    rm -f "$K4_DIR/registration_code"
    echo "Agent revoked; its registration code file is removed. Now run tfaiBackupNight once in the Apps Script editor:"
    echo "it must fail with E-AGENT-REVOKED. Then: bash release/qa/qa_run.sh <commit> --k4-check"
    exit 0
  fi
  step "4/4 K4 CHECK: what the backup agent did on $K4_DB"
  K4_STATE="$(TFAI_QA_DB_URL="$(urlpart url "$K4_DB")" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" k4-state \
    --agent "$K4_AGENT")" \
    || die "cannot read the K4 state of $K4_DB"
  echo "$K4_STATE" > "$RUN/k4_state.json"
  CHECKS_4="$(echo "$K4_STATE" | jq -c '
    . as $s | $s.runs as $r |
    ([$r[] | select(.outcome == "COMPLETE")] | first) as $c |
    (if $c == null then null else ([$r[] | select(.outcome == "RELEASED" and .set_id == $c.set_id)] | first) end) as $rel |
    {backup_authority: ($s.agent.backup_authority == true),
     set_written_and_completed: ($c != null),
     drive_reverified_and_released: ($rel != null and ([$s.sets[] | select(.set_id == $c.set_id and .state == "RELEASED"
                                     and .drive_verified)] | length) == 1),
     no_refused_tool_call: (([$r[] | select(.outcome == "REFUSED")] | length) == 0),
     skipped_unchanged_after_release: ($rel != null and ([$r[] | select(.outcome == "SKIPPED_UNCHANGED"
                                       and .run_no > $rel.run_no)] | length) > 0),
     staging_empty_unless_a_set_is_open: (([$s.sets[] | select(.state == "MATERIALIZED" or .state == "UPLOADING"
                                           or .state == "COMPLETE")] | length) > 0 or $s.staged_parts == 0),
     no_signed_request_refused: (([$s.refusals | to_entries[] | select(.key != "E-AGENT-REVOKED") | .value] | add // 0) == 0)}
    + (if $s.agent.status == "REVOKED" then
         {refused_after_revoke: (($s.refusals["E-AGENT-REVOKED"] // 0) >= 1), no_run_after_revoke: ($s.runs_after_revoke == 0)}
       else {} end)')"
  if [ "$(echo "$CHECKS_4" | jq 'all(.[]; . == true)')" = true ]; then RESULT_4="PASS"; else RESULT_4="FAIL"; fi
  K4_JSON="$(echo "$K4_STATE" | jq -c --arg run "$RUN_ID" --arg commit "$K4_COMMIT" --arg tool "$FULL" --arg db "$K4_DB" \
      --arg res "$RESULT_4" --argjson checks "$CHECKS_4" '
    {format: "tfai-qa-k4/1", run_id: $run, prepared_at_commit: $commit, check_commit: $tool, database: $db,
     agent: {status: .agent.status, revoked: (.agent.revoked_at != null)}, result: $res, checks: $checks,
     runs: [.runs[] | (.outcome + (if .code then " " + .code else "" end) + " " + .at[11:19] + "Z")],
     sets: [.sets[] | {state, parts, cipher_bytes, drive_verified, pruned}], refusals: .refusals}')"
  echo "$K4_JSON" > "$RUN/k4_result.json"
  echo "-----8<-----"
  echo "TFAI-QA-K4-SUMMARY v1"
  echo "$K4_JSON"
  echo "-----8<-----"
  echo "Run files: $RUN (no secrets)."
  [ "$RESULT_4" = PASS ]; exit $?
fi

# ---------------------------------------------------------------- rollback rehearsal (REL-R1-REV-006)
if [ "$MODE" = "--rollback-rehearsal" ]; then
  step "4/10 ROLLBACK REHEARSAL: $BASE_NAME, retained branch, upgrade, restore from the retained branch, its Worker"
  pause() { echo; echo ">>> $1"; read -r -p ">>> Press Enter when done (Ctrl-C stops; nothing else is changed by this script) " _ </dev/tty; }
  rel_op() { ( cd "$TMP/rel" && TFAI_DB_NAME="$DB_RR" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator "$PY" manage.py "$@" ); }
  setup_of() { TFAI_QA_DB_URL="$(urlpart url "$DB_RR")" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" setup; }
  night() {  # OP LABEL -> one night of the local K4 stand-in with the code of base_op or rel_op; its answer (one JSON line)
    TFAI_BK_LOGIN_URL="host=$DB_HOST port=$DB_PORT dbname=$DB_RR user=tfai_backup password=$TFAI_BACKUP_DB_PASSWORD" \
      "$1" tfai_bk local-cycle --code-file "$RR_BK/registration_code" --folder "$RR_BK/drive" > "$RUN/rr_night_$2.out" 2>&1 \
      || { echo "night $2 failed: $(codes "$RUN/rr_night_$2.out")" >&2; echo '{}'; return 0; }
    tail -1 "$RUN/rr_night_$2.out"
  }
  rr_worker() {  # DIR CONTRACT LABEL -> DIR's Worker deployed as the QA Worker with that database binding; ORIGIN set
    CFG="$1/worker/wrangler.qa.toml"
    cd "$1/worker"
    npm ci --ignore-scripts --no-audit --no-fund >/dev/null
    KV_ID_FILE="$STATE/kv_id"
    if [ ! -s "$KV_ID_FILE" ]; then
      npx wrangler kv namespace create "OAUTH_KV_QA" 2>&1 | grep -oE '[0-9a-f]{32}' | head -1 > "$KV_ID_FILE"
      [ -s "$KV_ID_FILE" ] || die "KV namespace not created"
    fi
    jq -r --arg name "$WORKER_NAME" --arg kv "$(cat "$KV_ID_FILE")" '
      "name = \"" + $name + "\"\nmain = \"src/index.js\"\ncompatibility_date = \"2026-11-01\"\ncompatibility_flags = [\"nodejs_compat\"]\nworkers_dev = true\n\n[vars]\nPUBLIC_ORIGIN = \"\"\n" +
      "INSTANCE_UID = \"" + .instance_uid + "\"\nCONTRACT_DIGEST = \"" + .contract_digest + "\"\n" +
      "SCHEMA_HEAD_MIN = \"" + (.schema_head|tostring) + "\"\nSCHEMA_HEAD_MAX = \"" + (.schema_head|tostring) + "\"\n" +
      "DEPLOY_EPOCH = \"" + (.deploy_epoch|tostring) + "\"\nDATA_CLASS = \"SYNTHETIC\"\n\n[[kv_namespaces]]\nbinding = \"OAUTH_KV\"\nid = \"" + $kv + "\"\n"' \
      <<<"$2" > "$CFG"
    cp "$CFG" "$RUN/wrangler.rr_$3.toml"
    DEPLOY_OUT="$(npx wrangler deploy --config "$CFG" 2>&1)" || { echo "$DEPLOY_OUT" | tail -20; die "the Worker deploy ($3) failed"; }
    ORIGIN="$(echo "$DEPLOY_OUT" | grep -oE "https://${WORKER_NAME}\.[a-z0-9-]+\.workers\.dev" | head -1)"
    cd "$REPO"
    [ -n "$ORIGIN" ] || die "deployed, but the workers.dev URL was not found in the output"
  }
  rr_version() {  # the id of the Worker version that serves all traffic now
    npx wrangler deployments status --json --config "$CFG" 2>/dev/null </dev/null | sed -n '/^{/,$p' \
      | jq -r '.versions | select(length == 1) | .[0].version_id'
  }
  base_op() { ( cd "$BASE_DIR" && TFAI_DB_NAME="$DB_RR" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator "$PY" manage.py "$@" ); }
  # REL-R1-FIX-004: an upgrade counts only with exit status 0 of upgrade.sh and of every program behind it (pipefail);
  # what it printed and its step log are checked besides
  rr_upgrade_base() {  # the base release's own upgrade.sh takes the R0 world to the base release
    ( cd "$BASE_DIR" && TFAI_DB_NAME="$DB_RR" TFAI_BACKUP_DB_URL="$(urlpart url "$DB_RR")" TFAI_UPGRADE_DIR="$RUN/upgrade_base" \
      TFAI_PG_ADMIN_URL="$OWNER_URL" PGPASSWORD="$OWNER_PW" TFAI_UPGRADE_BACKUP=QA_NO_BACKUP TFAI_UPGRADE_EXPECT_COMPANIES=1 \
      bash release/upgrade.sh ) > "$RUN/upgrade_base.out" 2>&1 </dev/null \
      || { echo "the base release's upgrade.sh ended with exit status $?" >&2; return 1; }
  }
  rr_upgrade() {  # the release's upgrade.sh, its steps shown while it runs; it reads the branch name from the terminal
    if ( cd "$TMP/rel" && TFAI_DB_NAME="$DB_RR" TFAI_UPGRADE_DIR="$RUN/upgrade_rr" TFAI_PG_ADMIN_URL="$OWNER_URL" \
         PGPASSWORD="$OWNER_PW" TFAI_UPGRADE_RESTORE_POINT="$PRE" \
         TFAI_BACKUP_DB_URL="host=$DB_HOST port=$DB_PORT dbname=$DB_RR user=tfai_migrator password=$TFAI_OPERATOR_DB_PASSWORD" \
         TFAI_BACKUP_RECIPIENT="$ARCH_PUB" TFAI_BACKUP_IDENTITY="$ARCH_DIR/age.key" bash release/upgrade.sh ) \
         </dev/tty 2>&1 | tee "$RUN/upgrade_rr.out" | grep --line-buffered -E "^== |^UPGRADE_|^E-"
    then return 0
    else echo "exit statuses of upgrade.sh, tee and grep: ${PIPESTATUS[*]}" >&2; return 1; fi
  }
  DB_RR="tfai_qa_${SHORT}_rr${STAMP}"; PRE="rr-pre-${STAMP}"; KEEP="rr-upgraded-${STAMP}"
  NEON='npx neonctl --project-id <QA project id>'   # the Owner's Neon CLI (npx neonctl auth once); the id is typed, never kept
  r0_world rr "$DB_RR"; CID_RR="$(jget "$W_SEED" .company_id)"; UID_RR="$W_UID"; CONN_RR="$W_CONN"
  if [ -n "$FROM" ]; then   # production's history: R0 upgraded by the deployed release's own upgrade.sh
    rr_upgrade_base && grep -q "^UPGRADE_OK schema_head=$BASE_HEAD$" "$RUN/upgrade_base.out" \
      || die "the upgrade of the R0 world to $BASE_NAME failed: $(codes "$RUN/upgrade_base.out") (see $RUN/upgrade_base.out)"
    echo "R0 world upgraded to $BASE_NAME with its own release/upgrade.sh"
    # REL-R1-UPD-007: what production has since its first upgrade, made with the base release's own commands
    RR_BK="$STATE/backup/$RUN_ID"; mkdir -p "$STATE/backup" && chmod 700 "$STATE/backup"; mkdir -m 700 "$RR_BK"
    test_key "$RR_BK" "TFAI QA backup test key" "qa-backup@synthetic.invalid" || die "gpg could not make the test key"
    base_op tfai_bk key-register --public-key "$RR_BK/public.asc" > "$RUN/rr_key.out" 2>&1 \
      || die "key-register failed: $(codes "$RUN/rr_key.out")"
    ( umask 077; base_op tfai_bk agent-register --label "qa-rr-backup" --backup-authority 2>/dev/null | tail -1 \
        | jq -j '.registration_code // empty' > "$RR_BK/registration_code" ) || die "agent-register (backup) failed"
    [ -s "$RR_BK/registration_code" ] || die "agent-register (backup) failed"
    base_op tfai_bk agent-register --label "qa-rr-intake" >/dev/null 2>&1 || die "agent-register (intake) failed"
    jq -n --arg acct "qa-owner-rr@synthetic.invalid" --arg sha "$(printf 'TFAI QA synthetic compliance record' | sha256sum | cut -d' ' -f1)" '
      {paths: {AI_DRIVE_CONNECTOR: "PERMITTED", OPERATOR_COPY: "NOT_USED", VERIFIER: "UNRESOLVED",
               EXPORT_WRITER: "UNRESOLVED", DATABASE_RETENTION: "UNRESOLVED", INDEPENDENT_BACKUP: "UNRESOLVED",
               DISCONNECTION_HANDLING: "UNRESOLVED", AGENT_INTAKE: "PERMITTED"},
       google_account: $acct, cloud_project_ids: ["tfai-qa-synthetic"],
       documents: [{url: "https://example.invalid/tfai-qa-synthetic-compliance", version: "QA", sha256: $sha}],
       lifecycle: {accounting_retention: "QA only, synthetic", on_disconnection: "QA only, synthetic"},
       note: "QA only, synthetic (rollback rehearsal). Not the decision for real data."}' > "$RUN/rr_compliance.json"
    base_op tfai_compliance_decide --file "$RUN/rr_compliance.json" --as "qa-owner-rr@synthetic.invalid" \
      > "$RUN/rr_compliance.out" 2>&1 || die "the compliance decision failed: $(codes "$RUN/rr_compliance.out")"
    NIGHT0="$(night base_op before)"
    RR_SET="$(jget "$NIGHT0" '.set_id // empty')"
    [ -n "$RR_SET" ] || die "the first backup night on $BASE_NAME made no set"
  fi
  SETUP0='{}'; if [ -n "$FROM" ]; then SETUP0="$(setup_of)" || die "cannot read the set-up rows"; fi
  echo "$SETUP0" > "$RUN/rr_setup_before.json"
  BEFORE="$(state_of "$DB_RR")"; echo "$BEFORE" > "$RUN/rr_before.json"
  BIND0="$(base_op tfai_contract)" || die "tfai_contract on the base installation failed"; echo "$BIND0" > "$RUN/rr_binding_before.json"
  base_op tfai_channel_key >/dev/null 2>&1 || true
  base_op tfai_channel_key --verify | grep -q CHANNEL_KEY_MATCH || die "channel key not recorded on the base installation"
  echo "$BASE_NAME installation $DB_RR: schema head $(jget "$BEFORE" .schema_head), $(jget "$BEFORE" '.counts | to_entries | map("\(.key)=\(.value)") | join(" ")')"
  # the base release's Worker on the base installation, as production runs now; its version is noted for the rollback
  rr_worker "$BASE_DIR" "$BIND0" before
  DB_URL="postgresql://tfai_app:${TFAI_DB_PASSWORD}@${DB_HOST}:${DB_PORT}/${DB_RR}?sslmode=require"
  printf '%s' "$DB_URL" | npx wrangler secret put DATABASE_URL --config "$CFG" >/dev/null; unset DB_URL
  printf '%s' "$TFAI_CHANNEL_KEY" | npx wrangler secret put TFAI_CHANNEL_KEY --config "$CFG" >/dev/null
  printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_ID --config "$CFG" >/dev/null
  printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_SECRET --config "$CFG" >/dev/null
  BASE_CFG="$CFG"
  HEALTH0="$(wait_healthz "$ORIGIN" "$BASE_HEAD")"; echo "$HEALTH0" > "$RUN/rr_healthz_before.json"
  BASE_VERSION="$(rr_version)" || true
  [[ "$BASE_VERSION" =~ ^[0-9a-f-]{36}$ ]] || die "the version of the base release's Worker was not found"
  echo "the Worker of $BASE_NAME answers with schema head $(echo "$HEALTH0" | jq -r .schema_head 2>/dev/null); its version is noted"
  ARCH_DIR="$STATE/archive/$RUN_ID"; mkdir -p "$STATE/archive" && chmod 700 "$STATE/archive"; mkdir -m 700 "$ARCH_DIR"
  ( umask 077; age-keygen -o "$ARCH_DIR/age.key" 2>/dev/null ) || die "age-keygen failed"
  ARCH_PUB="$(age-keygen -y "$ARCH_DIR/age.key")"
  export TFAI_UPGRADE_EXPECT_COMPANIES=1
  # REL-R1-VER-004: as in production (plan step D), the retained branch is made at the upgrade's RESTORE_POINT step,
  # under the fence; the upgrade waits, and goes on only when the typed name matches and nothing changed meanwhile
  echo ">>> When the upgrade prints UPGRADE_WAITING_FOR_RESTORE_POINT, in a SECOND window run:"
  echo ">>>   $NEON branches create --name $PRE --parent <rehearsal branch> --no-compute"
  echo ">>>   $NEON branches list      (check that $PRE is listed)"
  echo ">>> then type $PRE in THIS window and press Enter."
  rr_upgrade && grep -q "^UPGRADE_OK schema_head=$HEAD_WANT$" "$RUN/upgrade_rr.out" \
    && grep -q "STEP RESTORE_POINT OK" "$RUN/upgrade_rr/steps.log" \
    || { tail -5 "$RUN/upgrade_rr.out" >&2; die "the rehearsal's upgrade failed (see $RUN/upgrade_rr.out)"; }
  unset TFAI_UPGRADE_EXPECT_COMPANIES
  # the release on the upgraded database: every set-up row as before, its Worker healthy, the next backup night
  SETUP1='{}'; NIGHT1='{}'
  if [ -n "$FROM" ]; then SETUP1="$(setup_of)" || die "cannot read the set-up rows"; NIGHT1="$(night rel_op upgraded)"; fi
  echo "$SETUP1" > "$RUN/rr_setup_upgraded.json"
  BIND_UP="$(rel_op tfai_contract)" || die "tfai_contract on the upgraded database failed"
  rr_worker "$TMP/rel" "$BIND_UP" upgraded
  HEALTH1="$(wait_healthz "$ORIGIN" "$HEAD_WANT")"; echo "$HEALTH1" > "$RUN/rr_healthz_upgraded.json"
  echo "the Worker of $SHORT answers with schema head $(echo "$HEALTH1" | jq -r .schema_head 2>/dev/null)"
  UPGRADED="$(state_of "$DB_RR")"; echo "$UPGRADED" > "$RUN/rr_upgraded.json"
  echo "upgraded to schema head $(jget "$UPGRADED" .schema_head); this stands for a failure after the migration commit"
  # REL-R1-FIX-004: in the order of plan R-2. Step 1, the Worker: the noted version of the base release again, by wrangler
  # rollback; its health is checked after steps 2 and 3, until then the database is not at its schema head
  RB_OK=false
  if ( cd "$BASE_DIR/worker" && npx wrangler rollback "$BASE_VERSION" --config "$BASE_CFG" --message "rollback rehearsal" --yes ) \
      </dev/null > "$RUN/rr_wrangler_rollback.out" 2>&1 && [ "$(rr_version)" = "$BASE_VERSION" ]; then RB_OK=true; fi
  # step 2, the database
  pause "Restore the branch from $PRE at its head (latest data; the Console's Backup & Restore page restores only from a root branch, so the CLI): $NEON branches restore <rehearsal branch> $PRE --preserve-under-name $KEEP"
  RESTORED=""
  for _ in $(seq 1 24); do RESTORED="$(state_of "$DB_RR" 2>/dev/null)" && [ -n "$RESTORED" ] && break; sleep 5; done
  [ -n "$RESTORED" ] || die "the restored branch does not answer"
  # REL-R1-VER-004: the retained branch was made under the fence, so the restored database is fenced; the base
  # release's own command turns the fence off (plan R-2 step 3)
  FENCED="$RESTORED"; echo "$FENCED" > "$RUN/rr_restored_fenced.json"
  base_op tfai_maintenance --off >/dev/null || die "tfai_maintenance --off on the restored database failed"
  RESTORED="$(state_of "$DB_RR")" || die "the restored branch does not answer"
  echo "$RESTORED" > "$RUN/rr_restored.json"
  SETUP2='{}'; NIGHT2='{}'
  if [ -n "$FROM" ]; then SETUP2="$(setup_of)" || die "cannot read the set-up rows"; NIGHT2="$(night base_op restored)"; fi
  echo "$SETUP2" > "$RUN/rr_setup_restored.json"
  BIND1="$(base_op tfai_contract)" || die "tfai_contract on the restored database failed"; echo "$BIND1" > "$RUN/rr_binding_after.json"
  WRITE="$(TFAI_DB_NAME="$DB_RR" "$PY" "$HERE/qa_seed.py" write --user-id "$UID_RR" --connection-id "$CONN_RR" --company-id "$CID_RR")"
  # the fence is off and the Worker is back: the base release answers as before (plan R-2 step 4)
  HEALTH="$(wait_healthz "$ORIGIN" "$BASE_HEAD")"
  echo "$HEALTH" > "$RUN/rr_healthz.json"
  pause "A compute for the preserved upgraded branch: $NEON branches add-compute $KEEP --type read_write  (copy the Host it prints: ep-...neon.tech)"
  read -r -p ">>> Host of the backup branch's compute: " OLD_HOST </dev/tty
  [[ "$OLD_HOST" =~ ^[a-z0-9.-]+$ ]] || die "not a host name"
  OLD_URL="$(urlpart url "$DB_RR" | "$PY" -c 'import sys,urllib.parse as u;p=u.urlsplit(sys.stdin.read().strip());h=sys.argv[1];print(u.urlunsplit(p._replace(netloc=p.netloc.rsplit("@",1)[0]+"@"+h+(":"+str(p.port) if p.port else ""))))' "$OLD_HOST")"
  OLD_HEAD="$(opsql "$OLD_URL" -XAtqc "SELECT schema_head FROM tfai_instance WHERE id = 1" 2>/dev/null || true)"
  OLD_COUNTS="$(TFAI_QA_DB_URL="$OLD_URL" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" state 2>/dev/null | jq -c .counts || echo null)"
  RP_OK=false; grep -q "STEP RESTORE_POINT OK" "$RUN/upgrade_rr/steps.log" && RP_OK=true
  CHECKS="$(jq -n --argjson b "$BEFORE" --argjson r "$RESTORED" --argjson up "$UPGRADED" --argjson b0 "$BIND0" \
    --argjson f "$FENCED" --argjson rp "$RP_OK" \
    --argjson b1 "$BIND1" --argjson w "$WRITE" --arg h "$HEALTH" --arg oh "$OLD_HEAD" --argjson oc "$OLD_COUNTS" \
    --arg want "$HEAD_WANT" --argjson bh "$BASE_HEAD" --arg h0 "$HEALTH0" --arg h1 "$HEALTH1" --argjson rb "$RB_OK" \
    --argjson from "$([ -n "$FROM" ] && echo true || echo false)" --arg set "${RR_SET:-}" \
    --argjson s0 "$SETUP0" --argjson s1 "$SETUP1" --argjson s2 "$SETUP2" --argjson n1 "$NIGHT1" --argjson n2 "$NIGHT2" '
    def health($t; $head): ($t | try fromjson catch {}) | .ok == true and (.schema_head|tostring) == ($head|tostring) and .bindings_ok == true;
    def released($n): ([$n.log[]? | select(.[0] == "RELEASED" and .[1] == $set)] | length) == 1;
    {upgraded_to_release_head: ($up.schema_head|tostring == $want),
     restore_point_made_under_the_fence: ($rp and $f.mode == "MAINTENANCE" and $f.schema_head == $bh),
     restored_equals_base: ($r == $b), restored_schema_head: ($r.schema_head == $bh), restored_mode_normal: ($r.mode == "NORMAL"),
     binding_kept: ([$b1.instance_uid, $b1.contract_digest, $b1.deploy_epoch, $b1.schema_head] ==
                    [$b0.instance_uid, $b0.contract_digest, $b0.deploy_epoch, $b0.schema_head]),
     base_tool_call_authorized: ($w.ok == true),
     base_worker_healthz_before: health($h0; $bh), release_worker_healthz_upgraded: health($h1; $want),
     worker_version_rolled_back: $rb, base_worker_healthz: health($h; $bh),
     upgraded_database_preserved: ($oh == $want and $oc == $up.counts)}
    + (if $from then
         {setup_present: ($s0["tfai_bk.backup_key"].rows == 1 and $s0["tfai_bk.backup_set"].rows == 1 and $s0.tfai_agent.rows == 2
                          and $s0.tfai_compliance_event.rows >= 1),
          setup_kept_by_the_upgrade: ($s1 == $s0), setup_kept_by_the_restore: ($s2 == $s0),
          backup_night_on_the_upgraded_database: released($n1), backup_night_on_the_restored_database: released($n2)}
       else {} end)')"
  echo "$CHECKS" > "$RUN/rr_checks.json"
  RESULT_RR="$([ "$(echo "$CHECKS" | jq 'all(.[]; . == true)')" = true ] && echo PASS || echo FAIL)"
  RR_JSON="$(jq -nc --arg c "$SHORT" --arg run "$RUN_ID" --arg r "$RESULT_RR" --arg b "$BASE_NAME" --argjson bh "$BASE_HEAD" --argjson k "$CHECKS" \
    '{commit: $c, base: $b, base_schema_head: $bh, run: $run, rollback_rehearsal: $r, checks: $k, history_window_used: false}')"
  echo "$RR_JSON" > "$RUN/rr_result.json"
  step "10/10 SUMMARY (paste everything between the lines into the project thread)"
  echo "-----8<-----"
  echo "TFAI-QA-ROLLBACK-REHEARSAL v3"
  echo "$RR_JSON"
  echo "-----8<-----"
  [ -z "$FROM" ] || rm -f "$RR_BK/registration_code"
  echo "Run files: $RUN (no secrets). The QA Worker now runs $BASE_NAME; the next full qa_run.sh deploys the release again."
  echo "Clean-up when the evidence is recorded, children first: $NEON branches delete <rehearsal branch>, then $PRE, then $KEEP."
  [ "$RESULT_RR" = PASS ]; exit $?
fi

# ---------------------------------------------------------------- 4. upgrade with synthetic R0 data
step "4/10 UPGRADE: R0 with synthetic data, then release/upgrade.sh of $SHORT"
DB_U="tfai_qa_${SHORT}_u${STAMP}"
r0_world u "$DB_U"; CID_U="$(jget "$W_SEED" .company_id)"; UID_U="$W_UID"; CONN_U="$W_CONN"
BEFORE="$(state_of "$DB_U")"; echo "$BEFORE" > "$RUN/u_before.json"
echo "database $DB_U: R0 schema head $(jget "$BEFORE" .schema_head), $(jget "$BEFORE" '.counts | to_entries | map("\(.key)=\(.value)") | join(" ")')"
if command -v age >/dev/null && command -v age-keygen >/dev/null; then
  ARCH_DIR="$STATE/archive/$RUN_ID"; mkdir -p "$STATE/archive" && chmod 700 "$STATE/archive"; mkdir -m 700 "$ARCH_DIR"
  ( umask 077; age-keygen -o "$ARCH_DIR/age.key" 2>/dev/null ) || die "age-keygen failed"
  ARCH_PUB="$(age-keygen -y "$ARCH_DIR/age.key")"; ARCHIVE_U="TAKEN"
  echo "archive: R0's pre-upgrade archive through the Operator login tfai_migrator (ISSUE-0027)"
  t0="$(date +%s%N)"; U_RC=0; upgrade_archived "$DB_U" "$RUN/upgrade_u" || U_RC=$?; U_MS="$(ms_since "$t0")"
else
  ARCHIVE_U="NOT_EXECUTED: age is not installed (sudo apt-get install -y age)"; echo "archive: $ARCHIVE_U"
  t0="$(date +%s%N)"; U_RC=0; upgrade "$DB_U" "$RUN/upgrade_u" || U_RC=$?; U_MS="$(ms_since "$t0")"
fi
if [ "$U_RC" = 0 ]; then
  AFTER="$(state_of "$DB_U")"; echo "$AFTER" > "$RUN/u_after.json"
  WRITE="$(TFAI_DB_NAME="$DB_U" "$PY" "$HERE/qa_seed.py" write --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$CID_U")"
  CHECKS="$(jq -n --argjson b "$BEFORE" --argjson a "$AFTER" --argjson w "$WRITE" --arg want "$HEAD_WANT" '
    {upgrade_ok: true, counts_unchanged: ($a.counts == $b.counts), schema_head: ($a.schema_head|tostring == $want),
     mode_normal: ($a.mode == "NORMAL"), owner_only: ($a.membership_roles == ["OWNER"]),
     removed_tools_gone: ($a.removed_tools_present == 0), one_upgrade_audit: ($a.upgrade_audit_events == 1),
     write_after: ($w.ok == true)}')"
  if [ "$ARCHIVE_U" = TAKEN ]; then   # ISSUE-0027: the archive verified, and taken by a login without either privilege
    PLAIN="$(opsql "$(urlpart url "$DB_U")" -XAtqc "SELECT NOT (rolsuper OR rolbypassrls) FROM pg_roles WHERE rolname = 'tfai_migrator'" 2>/dev/null || true)"
    ARCH_FILE="$(cat "$RUN/upgrade_u/backup_archive.txt" 2>/dev/null || true)"
    ARCH_FIG="$(jq -c -n --slurpfile v <(grep '^{' "$RUN/upgrade_u/backup_verify.json" | tail -1) \
        --argjson by "$(stat -c %s "$ARCH_FILE" 2>/dev/null || echo 0)" --argjson ms "$U_MS" \
        '{archive_tables: $v[0].tables, archive_sources: $v[0].source_count, archive_bytes: $by, upgrade_seconds: ($ms / 1000)}' \
        2>/dev/null || echo '{}')"
    CHECKS="$(echo "$CHECKS" | jq -c --arg ok "$(grep -c '^STEP BACKUP OK ' "$RUN/upgrade_u/steps.log" || true)" \
        --arg plain "$PLAIN" --argjson f "$ARCH_FIG" '
      . + {archive_taken_and_verified: ($ok == "1" and (($f.archive_tables // 0) > 0)),
           archive_by_operator_login_without_bypass: ($plain == "t")}')"
    ARCHIVE_U="$([ "$(echo "$CHECKS" | jq '.archive_taken_and_verified and .archive_by_operator_login_without_bypass')" = true ] \
      && echo VERIFIED || echo FAILED)"
  fi
  echo "$CHECKS" > "$RUN/u_checks.json"
  if [ "$(echo "$CHECKS" | jq 'all(.[]; . == true)')" = true ] && grep -q "UPGRADE_OK" "$RUN/upgrade_u.out"; then
    RESULT_U="PASS"
  else
    RESULT_U="FAIL"; NOTE_U="checks: $(echo "$CHECKS" | jq -c 'with_entries(select(.value != true)) | keys')"
  fi
else
  RESULT_U="FAIL"; NOTE_U="$({ grep -o 'UPGRADE_FAILED step=[A-Z_]*' "$RUN/upgrade_u.out" || true; } | head -1) $({ grep -o 'E-[A-Z-]*' "$RUN/upgrade_u.out" || true; } | head -1)"
  [ "$ARCHIVE_U" = TAKEN ] && ARCHIVE_U="FAILED"
fi
echo "UPGRADE: $RESULT_U $NOTE_U (archive: $ARCHIVE_U)"

# ---------------------------------------------------------------- 5. interrupted upgrade and rollback
step "5/10 INTERRUPT: upgrade killed inside the migration transaction, then rollback and a new upgrade"
DB_K="tfai_qa_${SHORT}_k${STAMP}"
r0_world k "$DB_K"; CID_K="$(jget "$W_SEED" .company_id)"; UID_K="$W_UID"; CONN_K="$W_CONN"
BEFORE_K="$(state_of "$DB_K")"; echo "$BEFORE_K" > "$RUN/k_before.json"
K_URL="$(urlpart url "$DB_K")"
mkfifo "$RUN/lock.fifo"
opsql "$K_URL" -XAtq < "$RUN/lock.fifo" > "$RUN/lock.out" 2>&1 &
LOCK_PID=$!
exec 7>"$RUN/lock.fifo"
echo "BEGIN; LOCK TABLE public.tfai_instance IN ACCESS SHARE MODE; SELECT 'LOCKED';" >&7
for _ in $(seq 1 60); do grep -q LOCKED "$RUN/lock.out" && break; sleep 1; done
grep -q LOCKED "$RUN/lock.out" || die "could not take the test lock on $DB_K"
( cd "$TMP/rel" && TFAI_DB_NAME="$DB_K" TFAI_BACKUP_DB_URL="$K_URL" TFAI_UPGRADE_DIR="$RUN/upgrade_k" \
  TFAI_PG_ADMIN_URL="$OWNER_URL" PGPASSWORD="$OWNER_PW" TFAI_UPGRADE_BACKUP=QA_NO_BACKUP \
  exec setsid bash release/upgrade.sh ) \
  > "$RUN/upgrade_k.out" 2>&1 &
UPG_PID=$!
BLOCKED_AT=""
for _ in $(seq 1 600); do
  WAITING="$(opsql "$K_URL" -XAtq -c "SELECT count(*) FROM pg_locks l JOIN pg_class c ON c.oid = l.relation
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

# ---------------------------------------------------------------- 6. backup through the tfai_backup login
# WP-09a increment E (OPS-009; TFAI-BDR-S3-001 §§2 to 6). The INTERRUPT database, recovered and upgraded again, is the
# source: nothing uses it afterwards (the Worker and K4 use the UPGRADE database, whose backup agent and key stay K4's).
# The local K4 stand-in (operations/bk_local_agent.py) calls only the signed tools through the tfai_backup login, as
# K2's backup module does, and writes the set into $BK_DIR/drive laid out like the Owner's Drive folder TFAI-Backups.
# Neon Free plan (neon.com/docs/introduction/free-plan, last updated 2026-12-16, read 2026-12-17): 1 GB of storage per
# project, 5 GB of public network transfer per project per month; the QA project reports a branch logical size limit
# of 1,073,741,824 bytes, the default of tfai_bk.config (BDR §6). The restore's capacity check uses the same figure.
STORAGE_LIMIT="${TFAI_QA_STORAGE_LIMIT_BYTES:-1073741824}"
DB_B=""; DB_R=""; BK_DIR=""; BK_SET=""; BK_AGENT=""; B_FPR=""; CID_B2=""; B_FIG='{}'; R_FIG='{}'
bk_op() {  # an Operator command (manage.py ACTION ...) with the backup source as the database in use
  ( cd "$TMP/rel" && TFAI_DB_NAME="$DB_B" TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator \
    "$PY" manage.py "$@" )
}
sizes_now() { TFAI_QA_DB_URL="$OWNER_URL" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" sizes; }
backup_phase() {  # every step checked here (set -e does not apply inside a condition); NOTE_B names the failed step
  local t0 out
  sizes_now > "$RUN/b_sizes_before.json" || { NOTE_B="step sizes"; return 1; }
  out="$(TFAI_DB_NAME="$DB_B" "$PY" "$HERE/qa_seed.py" seed --user-id "$UID_K" --connection-id "$CONN_K" --label k2 \
         2> "$RUN/b_seed.err")" || { NOTE_B="step second-company $(codes "$RUN/b_seed.err")"; return 1; }
  CID_B2="$(jget "$out" '.company_id // empty')"
  [ -n "$CID_B2" ] || { NOTE_B="step second-company"; return 1; }
  test_key "$BK_DIR" "TFAI QA backup test key" "qa-backup@synthetic.invalid" || { NOTE_B="step test-key (gpg)"; return 1; }
  bk_op tfai_bk key-register --public-key "$BK_DIR/public.asc" > "$RUN/b_key.out" 2>&1 \
    || { NOTE_B="step key-register $(codes "$RUN/b_key.out")"; return 1; }
  B_FPR="$(tail -1 "$RUN/b_key.out" | jq -r '.fingerprint // empty' 2>/dev/null || true)"
  out="$(bk_op tfai_bk agent-register --label "qa-backup-$SHORT" --backup-authority 2>/dev/null | tail -1)"
  BK_AGENT="$(echo "$out" | jq -r '.agent_id // empty' 2>/dev/null || true)"
  ( umask 077; echo "$out" | jq -j '.registration_code // empty' > "$BK_DIR/registration_code" 2>/dev/null ); out=""
  [ -n "$BK_AGENT" ] && [ -s "$BK_DIR/registration_code" ] || { NOTE_B="step agent-register"; return 1; }
  # night 1: begin (MATERIALIZED), every part fetched and checked, manifest and marker written last, complete
  t0="$(date +%s%N)"
  TFAI_BK_LOGIN_URL="$BK_LOGIN" bk_op tfai_bk local-cycle --code-file "$BK_DIR/registration_code" \
    --folder "$BK_DIR/drive" > "$RUN/b_night1.out" 2>&1 || { NOTE_B="step night-1 $(codes "$RUN/b_night1.out")"; return 1; }
  B_N1_MS="$(ms_since "$t0")"
  BK_SET="$(tail -1 "$RUN/b_night1.out" | jq -r '.set_id // empty' 2>/dev/null || true)"
  [[ "$BK_SET" =~ ^[0-9a-f-]{36}$ ]] || { NOTE_B="step night-1 (no set)"; return 1; }
  # the staging peak, and each company's digest under the set's state, before anything else is written
  bk_op tfai_bk status 2>"$RUN/b_status.err" | tail -1 > "$RUN/b_status_night1.json" \
    && jq -e .staging_bytes "$RUN/b_status_night1.json" >/dev/null 2>&1 || { NOTE_B="step status"; return 1; }
  TFAI_DB_NAME="$DB_B" "$PY" "$HERE/qa_seed.py" digests --company "$CID_K" --company "$CID_B2" \
    > "$RUN/b_digests.json" 2> "$RUN/b_digests.err" || { NOTE_B="step digests $(codes "$RUN/b_digests.err")"; return 1; }
  # the folder as the Operator's tool reads it, without the key (BDR §11 steps 2 and 3)
  bk_op tfai_recover verify --folder "$BK_DIR/drive" --set "$BK_SET" > "$RUN/b_verify.out" 2>&1 \
    || { NOTE_B="step verify $(codes "$RUN/b_verify.out")"; return 1; }
  # night 2: the complete set re-verified in the folder and released (staging emptied), then nothing changed
  t0="$(date +%s%N)"
  TFAI_BK_LOGIN_URL="$BK_LOGIN" bk_op tfai_bk local-cycle --code-file "$BK_DIR/registration_code" \
    --folder "$BK_DIR/drive" > "$RUN/b_night2.out" 2>&1 || { NOTE_B="step night-2 $(codes "$RUN/b_night2.out")"; return 1; }
  B_N2_MS="$(ms_since "$t0")"
  bk_op tfai_bk agent-revoke --agent "$BK_AGENT" > "$RUN/b_revoke.out" 2>&1 \
    || { NOTE_B="step agent-revoke $(codes "$RUN/b_revoke.out")"; return 1; }
  rm -f "$BK_DIR/registration_code"
  TFAI_QA_DB_URL="$(urlpart url "$DB_B")" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" k4-state --agent "$BK_AGENT" \
    > "$RUN/b_state.json" \
    || { NOTE_B="step agent-state"; return 1; }
}
if [ "$RESULT_K" != "PASS" ]; then
  RESULT_B="NOT_EXECUTED"; NOTE_B="the INTERRUPT phase did not pass (its database is the backup source)"
else
  DB_B="$DB_K"
  step "6/10 BACKUP: one set of $DB_B through the tfai_backup login, fetched into a local folder"
  BK_DIR="$STATE/backup/$RUN_ID"; mkdir -p "$STATE/backup" && chmod 700 "$STATE/backup"; mkdir -m 700 "$BK_DIR"
  BK_LOGIN="host=$DB_HOST port=$DB_PORT dbname=$DB_B user=tfai_backup password=$TFAI_BACKUP_DB_PASSWORD"
  if backup_phase; then
    BK_MANIFEST="$BK_DIR/drive/TFAI-Backups/$BK_SET/$BK_SET.manifest.json"
    CHECKS_B="$(jq -n --argjson n1 "$(tail -1 "$RUN/b_night1.out")" --argjson n2 "$(tail -1 "$RUN/b_night2.out")" \
        --slurpfile st "$RUN/b_state.json" --slurpfile dg "$RUN/b_digests.json" --arg fpr "$B_FPR" \
        --arg ver "$(grep -cx SET_VERIFIED "$RUN/b_verify.out" || true)" '
      $n1.set_id as $s | $st[0] as $st |
      {key_registered: ($fpr | test("^[0-9A-F]{40}$")),
       night1_materialized_and_completed: ($n1.outcome == "MATERIALIZED"
         and ([$n1.log[] | select(.[0] == "COMPLETE" and .[1] == $s)] | length) == 1),
       folder_verified_without_the_key: ($ver == "1"),
       night2_released_then_unchanged: (([$n2.log[] | select(.[0] == "RELEASED" and .[1] == $s)] | length) == 1
         and $n2.outcome == "SKIPPED_UNCHANGED"),
       set_released_after_the_folder_check: (([$st.sets[] | select(.set_id == $s and .state == "RELEASED"
         and .drive_verified)] | length) == 1),
       staging_empty_after_release: ($st.staged_parts == 0),
       no_refused_call: (([$st.runs[] | select(.outcome == "REFUSED")] | length) == 0 and ($st.refusals | length) == 0),
       agent_revoked_afterwards: ($st.agent.status == "REVOKED"),
       both_companies_digested: (($dg[0] | keys | length) == 2)}')"
    echo "$CHECKS_B" > "$RUN/b_checks.json"
    B_FIG="$(jq -c -n --slurpfile m "$BK_MANIFEST" --slurpfile st1 "$RUN/b_status_night1.json" \
        --argjson n1 "$B_N1_MS" --argjson n2 "$B_N2_MS" --argjson mb "$(stat -c %s "$BK_MANIFEST")" '
      $m[0] as $m | $st1[0] as $st1 |
      {parts: $m.part_count, rows: ([$m.tables[].rows] | add), cipher_bytes: $m.cipher_bytes, manifest_bytes: $mb,
       egress_estimate_bytes: (([$m.tables[].parts[].cipher_bytes | (((. + 2) / 3) | floor) * 4] | add) + $mb),
       night1_seconds: ($n1 / 1000), night2_seconds: ($n2 / 1000),
       staging_bytes_after_night1: $st1.staging_bytes, source_database_bytes: $st1.database_bytes}')"
    if [ "$(echo "$CHECKS_B" | jq 'all(.[]; . == true)')" = true ]; then RESULT_B="PASS"
    else RESULT_B="FAIL"; NOTE_B="checks: $(echo "$CHECKS_B" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
  else
    RESULT_B="FAIL"
    if [ -n "$BK_AGENT" ] && [ -f "$BK_DIR/registration_code" ]; then   # do not leave an active test agent behind
      bk_op tfai_bk agent-revoke --agent "$BK_AGENT" > "$RUN/b_revoke.out" 2>&1 || true
      rm -f "$BK_DIR/registration_code"
    fi
  fi
fi
echo "BACKUP: $RESULT_B $NOTE_B"

# ---------------------------------------------------------------- 7. restore into a fresh database
# OPS-015 (FU-8; BDR §§8 to 11): a fresh database with the release installed (not bootstrapped) is the isolated target;
# the Operator's tool decrypts the set with the test key, checks the target, restores as tfai_migrator, reads back and
# computes each company's digest before the reinitialization; the comparison with the source's digests is made here.
restore_phase() {
  local t0
  t0="$(date +%s%N)"
  ( cd "$TMP/rel" && TFAI_DB_NAME="$DB_R" PGPASSWORD="$OWNER_PW" bash ops/install_local.sh ) > "$RUN/install_r.log" 2>&1 \
    || { NOTE_R="step install $(codes "$RUN/install_r.log")"; return 1; }
  R_INSTALL_MS="$(ms_since "$t0")"
  t0="$(date +%s%N)"
  TFAI_RECOVER_TARGET_URL="host=$DB_HOST port=$DB_PORT dbname=$DB_R user=tfai_migrator password=$TFAI_OPERATOR_DB_PASSWORD" \
    bk_op tfai_recover verify-company --folder "$BK_DIR/drive" --set "$BK_SET" --key-file "$BK_DIR/secret.asc" \
      --company "$CID_K" --company "$CID_B2" --storage-limit-bytes "$STORAGE_LIMIT" --out "$RUN/r_record.json" \
      > "$RUN/r_restore.out" 2>&1 || { NOTE_R="step verify-company $(codes "$RUN/r_restore.out")"; return 1; }
  R_RESTORE_MS="$(ms_since "$t0")"
  sizes_now > "$RUN/r_sizes_after.json" || { NOTE_R="step sizes"; return 1; }
  state_of "$DB_B" > "$RUN/r_source_after.json" || { NOTE_R="step source-state"; return 1; }
}
if [ "$RESULT_B" != "PASS" ]; then
  RESULT_R="NOT_EXECUTED"; NOTE_R="the BACKUP phase did not pass"
else
  DB_R="tfai_qa_${SHORT}_r${STAMP}"
  step "7/10 RESTORE: the set into the fresh database $DB_R, every company compared"
  if restore_phase; then
    CHECKS_R="$(jq -n --slurpfile rec "$RUN/r_record.json" --slurpfile m "$BK_MANIFEST" --slurpfile dg "$RUN/b_digests.json" \
        --slurpfile src "$RUN/r_source_after.json" --arg tag "$(grep -cx COMPANY_RESTORE_VERIFIED "$RUN/r_restore.out" || true)" '
      $rec[0] as $r | $m[0] as $m |
      {tool_says_verified: ($tag == "1" and $r.result == "VERIFIED"),
       read_back_checks: (($r.checks | length) > 0 and all($r.checks[]; . == true)),
       data_digest_equal: ($r.data_sha256 == $m.data_sha256),
       every_company_equal: ($r.company_digests == $dg[0] and ($dg[0] | length) == 2),
       rows_loaded_equal: ($r.restore.rows_loaded == ([$m.tables[].rows] | add)),
       both_companies_quarantined: ($r.restore.companies_quarantined == 2),
       source_untouched: ($src[0].mode == "NORMAL")}')"
    echo "$CHECKS_R" > "$RUN/r_checks.json"
    R_FIG="$(jq -c -n --slurpfile a "$RUN/r_sizes_after.json" --slurpfile b "$RUN/b_sizes_before.json" \
        --arg db "$DB_R" --argjson lim "$STORAGE_LIMIT" --argjson i "$R_INSTALL_MS" --argjson r "$R_RESTORE_MS" '
      {install_seconds: ($i / 1000), restore_seconds: ($r / 1000), target_database_bytes: $a[0].databases[$db],
       project_bytes_before_backup: $b[0].total_bytes, project_bytes_after_restore: $a[0].total_bytes,
       storage_limit_bytes: $lim, project_used_pct_after_restore: (($a[0].total_bytes * 1000 / $lim | floor) / 10)}')"
    if [ "$(echo "$CHECKS_R" | jq 'all(.[]; . == true)')" = true ]; then RESULT_R="PASS"
    else RESULT_R="FAIL"; NOTE_R="checks: $(echo "$CHECKS_R" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
  else
    RESULT_R="FAIL"
  fi
fi
echo "RESTORE: $RESULT_R $NOTE_R"

# ---------------------------------------------------------------- 8. QA Worker
ORIGIN=""; VERSION_ID=""; HEALTH=""; REG=""; MCP=""; APP=""; META=""; EVENTS=0; OUTCOMES='{}'
if [ "$MODE" = "--database-only" ]; then
  RESULT_W="NOT_EXECUTED"; NOTE_W="--database-only"
elif [ "$RESULT_U" != "PASS" ]; then
  RESULT_W="NOT_EXECUTED"; NOTE_W="the UPGRADE phase did not pass"
else
  step "8/10 WORKER: deploy $WORKER_NAME from $SHORT against $DB_U"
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
  BK_URL="postgresql://tfai_backup:${TFAI_BACKUP_DB_PASSWORD}@${DB_HOST}:${DB_PORT}/${DB_U}?sslmode=require"
  printf '%s' "$BK_URL" | npx wrangler secret put BACKUP_DATABASE_URL --config "$CFG" >/dev/null   # WP-09a backup module
  unset DB_URL BK_URL
  ORIGIN="$(echo "$DEPLOY_OUT" | grep -oE "https://${WORKER_NAME}\.[a-z0-9-]+\.workers\.dev" | head -1)"
  VERSION_ID="$(echo "$DEPLOY_OUT" | grep -oiE 'Version ID: *[0-9a-f-]+' | grep -oE '[0-9a-f-]{36}' | head -1)"
  [ -n "$ORIGIN" ] || die "deployed, but the workers.dev URL was not found in the output"
  echo "Deployed $WORKER_NAME (version ${VERSION_ID:-unknown})"
  sleep 10
  # `wrangler tail --format json` prints nothing when it connects, so the tail counts as ready at its first event:
  # /healthz is called until one arrives (at most 90 s). Its own process group, so that stopping it stops wrangler
  # too (an orphaned tail keeps its session open); its messages kept in tail.err.
  TAIL="$RUN/tail.jsonl"; TAIL_ERR="$RUN/tail.err"; : > "$TAIL"; : > "$TAIL_ERR"
  setsid npx wrangler tail "$WORKER_NAME" --format json > "$TAIL" 2> "$TAIL_ERR" &
  TAIL_PID=$!
  C="curl -s --max-time 20"
  tail_events() { jq -s '[.[] | select(type=="object" and .outcome)] | length' "$TAIL" 2>/dev/null || echo 0; }
  TAIL_READY_S=""
  for i in $(seq 1 30); do
    kill -0 "$TAIL_PID" 2>/dev/null || break
    $C -o /dev/null "$ORIGIN/healthz?warmup=$i" || true
    sleep 3
    if [ "$(tail_events)" -gt 0 ]; then TAIL_READY_S=$((i * 3)); break; fi
  done
  EV_WARMUP="$(tail_events)"
  HEALTH="$(wait_healthz "$ORIGIN" "$HEAD_WANT")"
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
  # WP-09a: an unsigned backup agent request reaches K3 through the tfai_backup login and is refused there (FU-1
  # E-AGENT-MALFORMED, audited); 503 E-UNAVAILABLE that stays would mean the backup login or its secret does not work
  AGENT="$(agent_probe "$ORIGIN" "$RUN/agent_probe.json")"
  AGENT_CODE="$(jq -r '.code // empty' "$RUN/agent_probe.json" 2>/dev/null || true)"
  for i in $(seq 1 10); do
    $C -o /dev/null "$ORIGIN/healthz?n=$i" || true; $C -o /dev/null -X POST "$ORIGIN/mcp" -d '{}' || true
    $C -o /dev/null "$ORIGIN/.well-known/oauth-authorization-server" || true; sleep 0.5
  done
  # the 36 calls above: wait until 30 of them have arrived, or until none has arrived for 8 s after the first one
  # (at most 60 s; earlier runs saw 32 to 35 of 37 calls)
  LAST_N=-1; SAME=0
  for _ in $(seq 1 30); do
    kill -0 "$TAIL_PID" 2>/dev/null || break
    N=$(( $(tail_events) - EV_WARMUP ))
    [ "$N" -ge 30 ] && break
    if [ "$N" -eq "$LAST_N" ] && [ "$N" -gt 0 ]; then SAME=$((SAME + 1)); [ "$SAME" -ge 4 ] && break; else SAME=0; fi
    LAST_N="$N"; sleep 2
  done
  kill -TERM -- "-$TAIL_PID" 2>/dev/null || kill "$TAIL_PID" 2>/dev/null || true
  wait "$TAIL_PID" 2>/dev/null || true; TAIL_PID=""
  # account ids in wrangler's messages are masked before they are shown
  [ -n "$TAIL_READY_S" ] || echo "wrangler tail saw no event within 90 s; its messages: $(tail -c 400 "$TAIL_ERR" \
    | sed -E 's/[0-9a-f]{32}/<id>/g' | tr '\n' ' ')"
  OUTCOMES="$(jq -sc '[.[] | select(type=="object" and .outcome) | .outcome] | group_by(.) | map({(.[0]): length}) | add // {}' "$TAIL" 2>/dev/null || echo '{}')"
  EVENTS="$(jq -s '[.[] | select(type=="object" and .outcome)] | length' "$TAIL" 2>/dev/null || echo 0)"
  CHECKS_W="$(jq -n --arg h "$HEALTH" --arg want "$HEAD_WANT" --arg reg "$REG" --arg mcp "$MCP" --arg app "$APP" \
      --arg app_signin "${APP_SIGNIN:-0}" --arg app_text "${APP_STATUS_TEXT:-0}" --arg app_cookie "${APP_COOKIE:-0}" \
      --arg meta "$META" --arg agent "$AGENT" --arg agent_code "${AGENT_CODE:-}" --argjson out "$OUTCOMES" \
      --argjson ev "$EVENTS" '
    ($h | fromjson? // {}) as $hj |
    {healthz_ok: ($hj.ok == true), healthz_schema_head: ($hj.schema_head|tostring == $want),
     healthz_bindings_ok: ($hj.bindings_ok == true), healthz_synthetic: ($hj.data_class == "SYNTHETIC"),
     register_201: ($reg == "201"), mcp_unauthenticated_401: ($mcp == "401"),
     app_unauthenticated_signin_only: ($app == "200" and ($app_signin|tonumber) > 0 and ($app_text|tonumber) == 0
       and ($app_cookie|tonumber) == 0), oauth_metadata_200: ($meta == "200"),
     agent_unsigned_refused_by_k3: ($agent == "400" and $agent_code == "E-AGENT-MALFORMED"),
     tail_events_seen: ($ev > 0), no_exceeded_cpu: (($out.exceededCpu // 0) == 0)}')"
  echo "$CHECKS_W" > "$RUN/w_checks.json"
  cd "$REPO"
  if [ "$(echo "$CHECKS_W" | jq 'all(.[]; . == true)')" = true ]; then RESULT_W="PASS"
  else RESULT_W="FAIL"; NOTE_W="checks: $(echo "$CHECKS_W" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
fi
echo "WORKER: $RESULT_W $NOTE_W"

# ---------------------------------------------------------------- 9. K4 preparation (--k4 only)
K4_AGENT=""; K4_FPR=""
if [ "$MODE" = "--k4" ] && [ "$RESULT_W" != "PASS" ]; then
  RESULT_4="NOT_EXECUTED"; NOTE_4="the WORKER phase did not pass"
elif [ "$MODE" = "--k4" ]; then
  step "9/10 K4: test key, backup agent and registration code on $DB_U"
  mkdir -p "$K4_DIR" && chmod 700 "$K4_DIR"
  KH="$K4_DIR/$RUN_ID"; mkdir -m 700 "$KH"
  test_key "$KH" "TFAI QA K4 test key" "qa-k4@synthetic.invalid" \
    || die "gpg could not make the test key (log $KH/gpg.log)"   # secret.asc: the restore drill's key
  cd "$TMP/rel"
  KEY_OUT="$("$PY" manage.py tfai_bk key-register --public-key "$KH/public.asc" 2>"$KH/key_register.err")" \
    || { tail -3 "$KH/key_register.err" >&2; die "key-register failed"; }
  KEY_JSON="$(echo "$KEY_OUT" | tail -1)"; echo "$KEY_JSON" > "$RUN/k4_key.json"
  K4_FPR="$(echo "$KEY_JSON" | jq -r '.fingerprint // empty')"
  AG_JSON="$("$PY" manage.py tfai_bk agent-register --label "qa-k4-$SHORT" --backup-authority 2>/dev/null | tail -1)" \
    || die "agent-register failed"
  K4_AGENT="$(echo "$AG_JSON" | jq -r '.agent_id // empty')"
  ( umask 077; echo "$AG_JSON" | jq -j '.registration_code // empty' > "$K4_DIR/registration_code" )
  AG_AUTH="$(echo "$AG_JSON" | jq -r '.backup_authority')"
  unset AG_JSON
  cd "$REPO"
  printf 'K4_RUN=%s\nK4_COMMIT=%s\nK4_DB=%s\nK4_AGENT=%s\n' "$RUN_ID" "$FULL" "$DB_U" "$K4_AGENT" > "$K4_DIR/current.env"
  CHECKS_4="$(jq -n --arg fpr "$K4_FPR" --arg agent "$K4_AGENT" --arg auth "$AG_AUTH" \
      --arg code_ok "$(grep -cE '^TFAI-AGENT-1\.[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$' "$K4_DIR/registration_code" || true)" '
    {key_registered: ($fpr | test("^[0-9A-F]{40}$")), agent_registered: ($agent | test("^[0-9a-f-]{36}$")),
     backup_authority: ($auth == "true"), registration_code_file: ($code_ok == "1")}')"
  echo "$CHECKS_4" > "$RUN/k4_checks.json"
  if [ "$(echo "$CHECKS_4" | jq 'all(.[]; . == true)')" = true ]; then RESULT_4="PASS"
  else RESULT_4="FAIL"; NOTE_4="checks: $(echo "$CHECKS_4" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
fi
[ "$MODE" = "--k4" ] && echo "K4: $RESULT_4 $NOTE_4"

# ---------------------------------------------------------------- 9. INTAKE (--intake only; WP-02 increment D)
# Interactive: the Owner sets up the agent's Apps Script project and the Drive folders while this run waits, because
# this run's passwords end with it. Counts and codes only are printed and kept; no Drive id, file name or URL.
IN_WAIT_S="${TFAI_QA_INTAKE_WAIT_S:-600}"
[[ "$IN_WAIT_S" =~ ^[0-9]{2,5}$ ]] || die "TFAI_QA_INTAKE_WAIT_S must be seconds (10 to 99999)"
in_state() {  # COMPANY -> what the agent did for it (qa_seed.py intake-state; owner URL, read only)
  TFAI_QA_DB_URL="$(urlpart url "$DB_U")" PGPASSWORD="$OWNER_PW" "$PY" "$HERE/qa_seed.py" intake-state \
    --agent "$IN_AGENT" --company-id "$1"
}
in_seed() { TFAI_DB_NAME="$DB_U" "$PY" "$HERE/qa_seed.py" "$@"; }
in_folder() {  # PROMPT -> a Drive folder id read from the terminal (the part after /folders/ in the folder's address)
  local v=""
  while :; do
    read -rp "$1: " v
    v="${v##*/folders/}"; v="${v%%[?#]*}"
    [[ "$v" =~ ^[A-Za-z0-9_-]{10,200}$ ]] && { printf '%s' "$v"; return 0; }
    echo "  not a Drive folder id; paste the folder's address or the id after /folders/" >&2
  done
}
in_wait() {  # COMPANY N LABEL -> waits until the company's Nth intake request is closed; its state in $RUN/i_LABEL.json
  local t0 st closed wk again=no
  t0="$(date +%s)"
  while :; do
    st="$(in_state "$1")" || { NOTE_I="step state-$3"; return 1; }
    closed="$(echo "$st" | jq -r --argjson n "$2" '.requests[$n - 1].closed // false')"
    if [ "$closed" = true ]; then echo "$st" > "$RUN/i_$3.json"; return 0; fi
    if [ $(( $(date +%s) - t0 )) -ge "$IN_WAIT_S" ]; then
      if [ "$again" = yes ]; then echo "$st" > "$RUN/i_$3.json"; NOTE_I="step wait-$3 (request not closed)"; return 1; fi
      wk="$(echo "$st" | jq -r --argjson n "$2" '.requests[$n - 1] | "\(.last_wake_result), attempts \(.wake_attempts), state \(.state)"')"
      echo "  The request is not closed after $IN_WAIT_S s (wake-up: $wk)."
      echo "  In the Apps Script editor run tfaiIntakeProcessNow once; this run waits another $IN_WAIT_S s."
      again=yes; t0="$(date +%s)"
    fi
    sleep 15
  done
}
intake_phase() {  # every step checked here; NOTE_I names the failed step
  local out code_ok
  mkdir -p "$IN_DIR" && chmod 700 "$IN_DIR"
  cd "$TMP/rel"
  # (a) the synthetic QA compliance record: AGENT_INTAKE PERMITTED, every other path UNRESOLVED (runbook §8.3)
  jq -n --arg acct "qa-owner-u@synthetic.invalid" --arg sha "$(printf 'TFAI QA synthetic compliance record' | sha256sum | cut -d' ' -f1)" '
    {paths: {AI_DRIVE_CONNECTOR: "UNRESOLVED", OPERATOR_COPY: "UNRESOLVED", VERIFIER: "UNRESOLVED",
             EXPORT_WRITER: "UNRESOLVED", DATABASE_RETENTION: "UNRESOLVED", INDEPENDENT_BACKUP: "UNRESOLVED",
             DISCONNECTION_HANDLING: "UNRESOLVED", AGENT_INTAKE: "PERMITTED"},
     google_account: $acct, cloud_project_ids: ["tfai-qa-synthetic"],
     documents: [{url: "https://example.invalid/tfai-qa-synthetic-compliance", version: "QA", sha256: $sha}],
     lifecycle: {accounting_retention: "QA only, synthetic", on_disconnection: "QA only, synthetic"},
     note: "QA only, synthetic (WP-02 increment D). Not the decision for real data."}' > "$RUN/i_compliance.json"
  "$PY" manage.py tfai_compliance_decide --file "$RUN/i_compliance.json" --as "qa-owner-u@synthetic.invalid" \
    > "$RUN/i_compliance.out" 2>&1 || { NOTE_I="step compliance $(codes "$RUN/i_compliance.out")"; return 1; }
  # (b) one intake agent, no backup authority; its code in a file only
  out="$("$PY" manage.py tfai_bk agent-register --label "qa-intake-$SHORT" 2>"$RUN/i_agent.err" | tail -1)" \
    || { NOTE_I="step agent-register $(codes "$RUN/i_agent.err")"; return 1; }
  IN_AGENT="$(echo "$out" | jq -r '.agent_id // empty')"
  ( umask 077; echo "$out" | jq -j '.registration_code // empty' > "$IN_DIR/registration_code" )
  unset out
  cd "$REPO"
  code_ok="$(grep -cE '^TFAI-AGENT-1\.[0-9a-f-]{36}\.[A-Za-z0-9_-]{43}$' "$IN_DIR/registration_code" || true)"
  [[ "$IN_AGENT" =~ ^[0-9a-f-]{36}$ ]] && [ "$code_ok" = 1 ] || { NOTE_I="step agent-register"; return 1; }
  printf 'IN_RUN=%s\nIN_COMMIT=%s\nIN_DB=%s\nIN_AGENT=%s\n' "$RUN_ID" "$FULL" "$DB_U" "$IN_AGENT" > "$IN_DIR/current.env"
  # (c) company B (a common parent of two companies' Inbox folders is what INSTALLATION_UNASSIGNED lists), both bound
  CID_I2="$(in_seed seed --user-id "$UID_U" --connection-id "$CONN_U" --label i2 2>"$RUN/i_seed.err" \
    | jq -r '.company_id // empty')" || true
  [[ "$CID_I2" =~ ^[0-9a-f-]{36}$ ]] || { NOTE_I="step second-company $(codes "$RUN/i_seed.err")"; return 1; }
  for c in "$CID_U" "$CID_I2"; do
    in_seed intake-bind --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$c" --agent "$IN_AGENT" \
      >> "$RUN/i_bind.out" 2>&1 || { NOTE_I="step bind $(codes "$RUN/i_bind.out")"; return 1; }
  done
  # (d) the Owner's setup, while this run waits
  echo
  echo "Intake agent registered and bound to company A ($CID_U) and company B ($CID_I2) on $DB_U."
  echo "Now, in your browser (docs/runbook/TFAI_K4_Intake_Setup.md §2 to §4, QA form):"
  echo "  1. script.google.com: New project 'TFAI QA Intake'. Project Settings: tick 'Show appsscript.json'."
  echo "     Editor: appsscript.json = agent/k4/appsscript.json; Code.gs = agent/k4/backup.js; a script file 'intake' ="
  echo "     agent/k4/intake.js, each from commit $SHORT (git show $SHORT:<path>). Save."
  echo "  2. Project Settings, Script Properties:"
  echo "       TFAI_K2_URL            $ORIGIN"
  echo "       TFAI_AGENT_CODE        the one line in $IN_DIR/registration_code  (clip.exe < $IN_DIR/registration_code)"
  echo "       TFAI_IN_RELEASE_DIGEST $(sha256sum < "$TMP/rel/agent/k4/intake.js" | cut -d' ' -f1)"
  echo "  3. Deploy, New deployment, Web app: execute as Me, access Anyone. Deploy and approve the permissions."
  echo "     Copy the Web app URL the dialog shows (it ends in /exec) into the Script Property TFAI_IN_WEBAPP_URL."
  echo "     Then run tfaiIntakeSetup in the editor: the log shows \"webapp_url_registered\":true."
  echo "  4. Google Drive (My Drive): a folder 'TFAI QA Clients' holding folders 'QA-A Inbox' and 'QA-B Inbox' and one"
  echo "     synthetic PDF loose beside them; folders 'QA-A Processed' and 'QA-B Processed' at the top of My Drive."
  echo "     Into 'QA-A Inbox': one small synthetic PDF, one CSV, one Google Doc, one Google Sheet, one ZIP file."
  echo "     'QA-B Inbox' stays empty. Upload the CSV as a file (Drive settings: 'Convert uploads' off). Do not run"
  echo "     the backup functions in this project."
  echo "Do not paste the registration code, the web-app URL or folder ids into the project thread."
  while :; do
    read -rp "Press Enter when tfaiIntakeSetup shows webapp_url_registered true (or type stop): " ans
    [ "$ans" = stop ] && { NOTE_I="stopped by the Owner before the requests"; return 1; }
    [ "$(in_state "$CID_U" | jq -r '.agent.webapp_url_registered')" = true ] && break
    echo "  K3 has no web-app URL for this agent yet: deploy the web app, then run tfaiIntakeSetup again."
  done
  # (e) the four folders; (f) the root requests, registered by the agent at its next run
  echo "Paste each folder's address from Drive (or the id after /folders/):"
  local ia pa ib pb
  ia="$(in_folder "  QA-A Inbox")"; pa="$(in_folder "  QA-A Processed")"
  ib="$(in_folder "  QA-B Inbox")"; pb="$(in_folder "  QA-B Processed")"
  [ "$(printf '%s\n' "$ia" "$pa" "$ib" "$pb" | sort -u | wc -l)" = 4 ] || { NOTE_I="step folders (two are the same)"; return 1; }
  in_seed intake-roots --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$CID_U" --inbox "$ia" \
    --processed "$pa" > "$RUN/i_roots_a.json" 2>&1 || { NOTE_I="step roots-A $(codes "$RUN/i_roots_a.json")"; return 1; }
  in_seed intake-roots --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$CID_I2" --inbox "$ib" \
    --processed "$pb" > "$RUN/i_roots_b.json" 2>&1 || { NOTE_I="step roots-B $(codes "$RUN/i_roots_b.json")"; return 1; }
  unset ia pa ib pb
  # (g) request 1: company A's Inbox (the roots are registered first in the same run)
  local n=0 scope label
  for spec in "INBOX r1" "INBOX r2" "INSTALLATION_UNASSIGNED r3"; do
    scope="${spec% *}"; label="${spec#* }"; n=$((n + 1))
    echo "Request $n: $scope for company A, wake-up sent; waiting until the agent closes it (about two minutes)."
    in_seed intake-request --user-id "$UID_U" --connection-id "$CONN_U" --company-id "$CID_U" --scope "$scope" \
      > "$RUN/i_req_$label.json" 2>"$RUN/i_req_$label.err" || { NOTE_I="step request-$label $(codes "$RUN/i_req_$label.err")"; return 1; }
    echo "  wake-up: $(jq -r '"\(.wake) \(.http_status // "")\(.reason // "")"' "$RUN/i_req_$label.json")"
    in_wait "$CID_U" "$n" "$label" || return 1
  done
  in_state "$CID_I2" > "$RUN/i_b.json" || { NOTE_I="step state-B"; return 1; }
  # (j) revoke the agent; its code file goes
  ( cd "$TMP/rel" && "$PY" manage.py tfai_bk agent-revoke --agent "$IN_AGENT" ) > "$RUN/i_revoke.out" 2>&1 \
    || { NOTE_I="step agent-revoke $(codes "$RUN/i_revoke.out")"; return 1; }
  rm -f "$IN_DIR/registration_code"
  in_state "$CID_U" > "$RUN/i_final.json" || { NOTE_I="step state-final"; return 1; }
}
if [ "$MODE" = "--intake" ] && [ "$RESULT_W" != "PASS" ]; then
  RESULT_I="NOT_EXECUTED"; NOTE_I="the WORKER phase did not pass"
elif [ "$MODE" = "--intake" ]; then
  step "9/10 INTAKE: compliance record, intake agent, two companies on $DB_U; then the Owner's Apps Script and Drive"
  if intake_phase; then
    # Expected (docs/runbook/TFAI_K4_Intake_Setup.md §4): the QA instance is SYNTHETIC, so each of the five files ends
    # E-DATA-CLASS at K3's last step (from WP-03 a ZIP is an accepted intake type, so it no longer ends E-VERIFY-TYPE);
    # every item failed, so each INBOX request closes FAILED (FSD 1.0 FU-2 request states). R1A2-REV-008 (WP-02 D-19):
    # before real-data admission the data-class gate runs before anything of a file is written, so no source (live or
    # REJECTED), no intake or native-export receipt, no native source, no file name and only code and method in the
    # refusal audit
    CHECKS_I="$(jq -n --slurpfile r1 "$RUN/i_r1.json" --slurpfile r2 "$RUN/i_r2.json" --slurpfile r3 "$RUN/i_r3.json" \
        --slurpfile b "$RUN/i_b.json" --slurpfile f "$RUN/i_final.json" '
      def failed(q; k): [q.items[] | select(.state == "FAILED" and .kind == k) | .count] | add // 0;
      def codes(q): [q.items[] | .error_code // empty] + [q.receipts[] | .reason // empty] | unique;
      $r1[0] as $s1 | $r2[0] as $s2 | $r3[0] as $s3 | $s1.requests[0] as $q1 | $s2.requests[1] as $q2 |
      $s3.requests[2] as $q3 |
      {instance_synthetic: ($s1.data_class == "SYNTHETIC"),
       roots_registered_a: ($s1.roots.INBOX == 1 and $s1.roots.PROCESSED == 1
                            and ([$s1.root_requests[] | select(.state == "REGISTERED")] | length) == 2),
       roots_registered_b: ($b[0].roots.INBOX == 1 and $b[0].roots.PROCESSED == 1),
       wake_sent_each: ([$q1, $q2, $q3] | all(.last_wake_result == "SENT")),
       r1_closed_all_failed: ($q1.state == "FAILED" and $q1.files_seen == 5 and $q1.files_failed == 5
                              and $q1.files_done == 0),
       r1_files_end_data_class: (failed($q1; "FILE") == 3 and failed($q1; "NATIVE") == 2
                                 and ([$q1.items[] | select(.state == "FAILED") | .error_code] | unique) == ["E-DATA-CLASS"]),
       r1_no_rejected_receipt: (([$q1.receipts[] | select(.outcome == "REJECTED") | .count] | add // 0) == 0),
       r1_no_other_code: (codes($q1) - ["E-DATA-CLASS"] == []),
       no_export_receipt: ($s1.export_receipts == {}),
       r2_same_end: ($q2.state == "FAILED" and $q2.files_seen == 5 and failed($q2; "FILE") == 3 and failed($q2; "NATIVE") == 2
                     and codes($q2) - ["E-DATA-CLASS"] == []),
       r2_no_export_receipt: ($s2.export_receipts == {}),
       r3_unassigned_reported: ($q3.state == "DONE" and ($q3.reports.UNASSIGNED // 0) >= 1 and ($q3.items | length) == 0),
       no_live_source: (($f[0].sources | keys | map(select(startswith("REJECTED/") | not))) == []
                        and $b[0].sources == {}),
       no_rejected_source: ($f[0].rejected_sources == {}),
       refusals_data_class_only: (($f[0].refusals | keys) - ["E-DATA-CLASS"] == []),
       nothing_of_a_file_kept: ($f[0].kept == {"intake_receipts": 0, "native_sources": 0, "item_names": 0,
                                                "report_names_or_detail": 0, "refusal_detail_other_keys": 0}),
       company_b_untouched: (($b[0].requests | length) == 0 and $b[0].export_receipts == {}),
       agent_revoked: ($f[0].agent.status == "REVOKED")}')"
    echo "$CHECKS_I" > "$RUN/i_checks.json"
    if [ "$(echo "$CHECKS_I" | jq 'all(.[]; . == true)')" = true ]; then RESULT_I="PASS"
    else RESULT_I="FAIL"; NOTE_I="checks: $(echo "$CHECKS_I" | jq -c 'with_entries(select(.value != true)) | keys')"; fi
  else
    RESULT_I="FAIL"
    if [[ "$IN_AGENT" =~ ^[0-9a-f-]{36}$ ]]; then   # never leave the agent active; keep what it did for the summary
      ( cd "$TMP/rel" && "$PY" manage.py tfai_bk agent-revoke --agent "$IN_AGENT" ) > "$RUN/i_revoke.out" 2>&1 \
        && rm -f "$IN_DIR/registration_code" || NOTE_I="$NOTE_I; the agent is NOT revoked (log $RUN/i_revoke.out)"
      in_state "$CID_U" > "$RUN/i_final.json" 2>/dev/null || rm -f "$RUN/i_final.json"
    fi
    cd "$REPO"
  fi
  # the counts the Owner pastes, per request: state, items by kind/state/code, receipts, reports
  I_FIG="$(jq -c -n --slurpfile f "$RUN/i_final.json" '$f[0] | {export_receipts, sources, rejected_sources, refusals,
     requests: [.requests[] | {scope, state, files_seen, files_done, files_failed, last_wake_result, wake_attempts,
                run_count, items, receipts, reports}]}' 2>/dev/null || echo '{}')"
fi
[ "$MODE" = "--intake" ] && echo "INTAKE: $RESULT_I $NOTE_I"

# ---------------------------------------------------------------- 10. summary (no secrets, no hosts)
cd "$REPO"
RESULT_JSON="$(jq -nc --arg run "$RUN_ID" --arg commit "$FULL" --arg r0 "$R0_SHA" --arg want "$HEAD_WANT" \
  --arg du "$DB_U" --arg dk "$DB_K" --arg ru "$RESULT_U" --arg rk "$RESULT_K" --arg rw "$RESULT_W" \
  --arg nu "$NOTE_U" --arg nk "$NOTE_K" --arg nw "$NOTE_W" --arg ver "${VERSION_ID:-}" --argjson ev "$EVENTS" \
  --arg r4 "$RESULT_4" --arg n4 "$NOTE_4" --arg agent "$K4_AGENT" --arg fpr "$K4_FPR" \
  --arg ri "$RESULT_I" --arg ni "$NOTE_I" --arg iagent "$IN_AGENT" --argjson ifig "$I_FIG" \
  --arg db_b "$DB_B" --arg db_r "$DB_R" --arg rb "$RESULT_B" --arg rr "$RESULT_R" --arg nb "$NOTE_B" --arg nr "$NOTE_R" \
  --argjson bfig "$B_FIG" --argjson rfig "$R_FIG" --arg arch "$ARCHIVE_U" --argjson afig "$ARCH_FIG" \
  --argjson out "$OUTCOMES" --arg psql "$(psql --version)" --arg py "$("$PY" -V 2>&1)" \
  --arg node "$(node -v 2>/dev/null || echo none)" --arg wr "$(npx wrangler --version 2>/dev/null | tail -1 || echo none)" '
  {format: "tfai-qa-run/1", run_id: $run, commit: $commit, r0_commit: $r0, schema_head_expected: ($want|tonumber),
   databases: {upgrade: $du, interrupt: $dk, backup_source: $db_b, restore: $db_r},
   results: {UPGRADE_MIGRATION: $ru, INTERRUPTION_RECOVERY: $rk, BACKUP_MATERIALIZATION: $rb,
             RESTORE_VERIFICATION: $rr, QA_DEPLOYMENT: $rw, K4_PREPARATION: $r4, INTAKE_REAL_DRIVE: $ri},
   notes: {upgrade: $nu, interrupt: $nk, backup: $nb, restore: $nr, worker: $nw, k4: $n4, intake: $ni},
   upgrade_archive: ({state: $arch} + $afig),
   backup: ($bfig + $rfig),
   k4: {agent_id: $agent, key_fingerprint: $fpr},
   intake: ({agent_id: $iagent} + $ifig),
   worker: {name: "taxfinanceai-qa", version_id: $ver, tail_events: $ev, outcomes: $out},
   tools: {psql: $psql, python: $py, node: $node, wrangler: $wr}}')"
for f in u_checks k_checks b_checks r_checks w_checks k4_checks i_checks; do
  [ -f "$RUN/$f.json" ] && RESULT_JSON="$(echo "$RESULT_JSON" | jq -c --slurpfile c "$RUN/$f.json" --arg k "$f" '.checks[$k] = $c[0]')"
done
echo "$RESULT_JSON" > "$RUN/qa_result.json"
step "10/10 SUMMARY (paste everything between the lines into the project thread)"
echo "-----8<-----"
echo "TFAI-QA-RUN-SUMMARY v1"
echo "$RESULT_JSON"
echo "-----8<-----"
[ -n "$ORIGIN" ] && echo "QA Worker URL (keep it out of Git): $ORIGIN"
echo "Run files: $RUN (no secrets). No password of this run was kept: they ended with it."
[ -n "$ARCH_DIR" ] && echo "UPGRADE archive identity: $ARCH_DIR (synthetic age identity; keep it out of Git)"
[ -n "$BK_DIR" ] && echo "BACKUP phase files: $BK_DIR (synthetic test key pair and the local Drive folder; keep it out of Git)"
if [ "$RESULT_4" = PASS ]; then
  echo "K4: agent registered on $DB_U. Next, docs/runbook/TFAI_K4_Backup_Setup.md: Script Property TFAI_K2_URL is the"
  echo "QA Worker URL above; TFAI_AGENT_CODE is the one line in $K4_DIR/registration_code (copy it to the clipboard with"
  echo "  clip.exe < $K4_DIR/registration_code"
  echo "and do not paste it into the project thread). Until --k4-revoke, run only --k4-check and --k4-revoke: any other"
  echo "run gives the QA roles new passwords, and the QA Worker that K4 calls stops reaching its database."
fi
[ "$RESULT_U" = PASS ] && [ "$RESULT_K" = PASS ] && [ "$RESULT_B" = PASS ] && [ "$RESULT_R" = PASS ] \
  && { [ "$RESULT_W" = PASS ] || [ "$MODE" = "--database-only" ]; } \
  && { [ "$MODE" != "--k4" ] || [ "$RESULT_4" = PASS ]; } \
  && { [ "$MODE" != "--intake" ] || [ "$RESULT_I" = PASS ]; }
