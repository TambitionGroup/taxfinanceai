#!/usr/bin/env bash
# Stage 3 V-11 / V-15: deploy a SYNTHETIC test Worker "taxfinanceai-qa" against the Stage 3 Neon QA project.
# Owner-run in WSL (Owner decision 2026-12-11 22:03 and 22:13 UTC). Synthetic data only; free plans; no production change.
#
# What it does
#   1. Checks that the Neon URL you paste belongs to the QA project (marker tables public.test_key and
#      public.backup_chunk in its neondb database, created by the builder in Stage 3) and refuses otherwise.
#   2. Checks out the release tag v0.1.0-phase1 into a temporary git worktree of THIS repository.
#   3. Installs the R0 roles and schema into a new database "tfai_qa" of the QA project (ops/install_local.sh,
#      the same script as every install). Passwords and keys are generated here and kept only in
#      ~/.tfai-qa/secrets.env (mode 600); nothing secret is printed.
#   4. Deploys the Worker under the separate name "taxfinanceai-qa" with its own KV namespace and its own secrets
#      (tfai_app URL of tfai_qa, a new channel key). The production Worker "taxfinanceai" is never touched.
#   5. V-11 / V-15 checks: /healthz, one dynamic client registration, unauthenticated /mcp; 30 requests while
#      `wrangler tail` records every invocation outcome; any "exceededCpu" fails V-15.
#   6. Prints a SUMMARY block with no secrets. Paste that block into the project thread.
#
# Requirements (as for the production install, runbook §1): git, Node 22 with npx, wrangler logged in
# (`npx wrangler whoami`), psql 17, Python 3.12 with this repository's .venv, curl, jq.
#
# Usage, from the root of your taxfinanceai checkout in WSL:
#   git fetch origin docs/rereview-stage2-architecture
#   git show origin/docs/rereview-stage2-architecture:docs/rereview/stage3/test_worker/deploy_qa_worker.sh > ~/deploy_qa_worker.sh
#   bash ~/deploy_qa_worker.sh
# When asked, paste the QA project's owner connection URL (Neon Console > tfai-stage3-qa-synthetic > Connect,
# database neondb, connection pooling OFF). It is read silently and not stored.
#
# Re-running: a second run reuses ~/.tfai-qa/secrets.env and skips the install if tfai_qa already exists.
set -euo pipefail
echo "STOP: superseded by release/qa/qa_run.sh (review finding WP00-REV-003: this Stage 3 script kept the QA passwords in ~/.tfai-qa/secrets.env)." >&2; exit 1

WORKER_NAME="taxfinanceai-qa"
TAG="v0.1.0-phase1"
DB_NAME="tfai_qa"
STATE="$HOME/.tfai-qa"
REPO="$(git rev-parse --show-toplevel 2>/dev/null || true)"

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

[ -n "$REPO" ] || die "run this from inside your taxfinanceai git checkout"
for t in git npx psql curl jq; do command -v "$t" >/dev/null || die "missing tool: $t"; done
PY="${TFAI_PYTHON:-$REPO/.venv/bin/python}"
[ -x "$PY" ] || die "no Python venv at $PY (set TFAI_PYTHON)"
psql --version | grep -q " 17" || die "psql 17 is required"
mkdir -p "$STATE" && chmod 700 "$STATE"

# ---------------------------------------------------------------- 1. QA project URL and guard
step "1/6 QA database URL"
read -rsp "Paste the QA project owner URL (database neondb, pooling off): " OWNER_URL; echo
[ -n "$OWNER_URL" ] || die "empty URL"
case "$OWNER_URL" in *-pooler.*) die "use the direct URL (connection pooling OFF)";; esac
export PGSSLMODE="${PGSSLMODE:-require}" PGCONNECT_TIMEOUT=15
MARK="$(psql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tablename IN ('test_key','backup_chunk')")" \
  || die "cannot connect with this URL"
[ "$MARK" = "2" ] || die "this database does not carry the Stage 3 QA markers (test_key, backup_chunk): not the QA project; nothing changed"
PROD_LIKE="$(psql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_tables WHERE tablename='tfai_company'")"
[ "$PROD_LIKE" = "0" ] || die "neondb holds TaxFinanceAI tables: refusing"
NEON_HOST="$(echo "$OWNER_URL" | sed -E 's#^[a-z]+://[^@]*@([^/:?]+).*#\1#')"
[ -n "$NEON_HOST" ] || die "cannot read the host from the URL"
echo "QA project confirmed (marker tables present). Host: ${NEON_HOST%%.*}.…"

# ---------------------------------------------------------------- 2. release worktree
step "2/6 Release $TAG in a temporary worktree"
git -C "$REPO" fetch -q origin "refs/tags/$TAG:refs/tags/$TAG" || true
git -C "$REPO" rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG not found"
WT="$(mktemp -d /tmp/tfai-qa-wt.XXXXXX)"
cleanup() { git -C "$REPO" worktree remove --force "$WT" >/dev/null 2>&1 || true; rm -rf "$WT"; }
trap cleanup EXIT
rmdir "$WT"; git -C "$REPO" worktree add -q --detach "$WT" "$TAG"
echo "Worktree at $TAG: $(git -C "$WT" rev-parse --short HEAD)"

# ---------------------------------------------------------------- 3. roles and schema in tfai_qa
step "3/6 Install roles and schema into database $DB_NAME"
if [ ! -f "$STATE/secrets.env" ]; then
  rnd() { "$PY" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
  umask 077
  { echo "TFAI_OPERATOR_DB_PASSWORD=$(rnd)"; echo "TFAI_DB_PASSWORD=$(rnd)"; echo "TFAI_SECRET_KEY=$(rnd)";
    echo "TFAI_CHANNEL_KEY=$("$PY" -c 'import secrets;print(secrets.token_hex(32))')"
    echo "TFAI_QA_OWNER_PASSWORD=$(rnd)"; } > "$STATE/secrets.env"
fi
set -a; . "$STATE/secrets.env"; set +a
export TFAI_PG_SUPER_URL="$OWNER_URL" TFAI_DB_HOST="$NEON_HOST" TFAI_DB_PORT="${QA_DB_PORT:-5432}" TFAI_DB_NAME="$DB_NAME" TFAI_PYTHON="$PY"
EXISTS="$(psql "$OWNER_URL" -XAtq -c "SELECT count(*) FROM pg_database WHERE datname='$DB_NAME'")"
if [ "$EXISTS" = "0" ]; then
  (cd "$WT" && bash ops/install_local.sh) || die "install failed; record the output, do not work around it by hand"
else
  echo "$DB_NAME exists: install skipped (re-run)"
fi
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
# the instance row and a synthetic first user (never a real e-mail); a re-run finds it bootstrapped
PWF="$(mktemp "$STATE/pw.XXXXXX")"; printf '%s' "$TFAI_QA_OWNER_PASSWORD" > "$PWF"
BOOT="$(cd "$WT" && "$PY" manage.py tfai_bootstrap --email qa-owner@synthetic.invalid --password-file "$PWF" 2>&1 || true)"
echo "$BOOT" | grep -oE "BOOTSTRAPPED first_user_id=[0-9]+|E-BOOT-EXISTS" || { rm -f "$PWF"; echo "$BOOT" | tail -3; die "bootstrap failed"; }
rm -f "$PWF"
(cd "$WT" && "$PY" manage.py tfai_channel_key >/dev/null 2>&1) || true   # sets the key once; a re-run keeps it
(cd "$WT" && "$PY" manage.py tfai_channel_key --verify) | grep -q CHANNEL_KEY_MATCH || die "channel key not recorded"
CONTRACT="$(cd "$WT" && "$PY" manage.py tfai_contract)"
echo "$CONTRACT" | jq -e '.data_class == "SYNTHETIC"' >/dev/null || die "the QA instance is not SYNTHETIC: refusing"

# ---------------------------------------------------------------- 4. deploy taxfinanceai-qa
step "4/6 Deploy Worker $WORKER_NAME"
cd "$WT/worker"
npm ci --ignore-scripts --no-audit --no-fund >/dev/null
CFG="$WT/worker/wrangler.qa.toml"
KV_ID_FILE="$STATE/kv_id"
if [ ! -s "$KV_ID_FILE" ]; then
  npx wrangler kv namespace create "OAUTH_KV_QA" 2>&1 | grep -oE '"?id"?[[:space:]]*[=:][[:space:]]*"[0-9a-f]{32}"' | grep -oE '[0-9a-f]{32}' | head -1 > "$KV_ID_FILE"
  [ -s "$KV_ID_FILE" ] || die "KV namespace not created"
fi
jq -r --arg name "$WORKER_NAME" --arg kv "$(cat "$KV_ID_FILE")" '
  "name = \"" + $name + "\"\nmain = \"src/index.js\"\ncompatibility_date = \"2026-11-01\"\ncompatibility_flags = [\"nodejs_compat\"]\nworkers_dev = true\n\n[observability]\nenabled = true\n\n[vars]\nPUBLIC_ORIGIN = \"\"\n" +
  "INSTANCE_UID = \"" + .instance_uid + "\"\nCONTRACT_DIGEST = \"" + .contract_digest + "\"\n" +
  "SCHEMA_HEAD_MIN = \"" + (.schema_head|tostring) + "\"\nSCHEMA_HEAD_MAX = \"" + (.schema_head|tostring) + "\"\n" +
  "DEPLOY_EPOCH = \"" + (.deploy_epoch|tostring) + "\"\nDATA_CLASS = \"SYNTHETIC\"\n\n[[kv_namespaces]]\nbinding = \"OAUTH_KV\"\nid = \"" + $kv + "\"\n"' \
  <<<"$CONTRACT" > "$CFG"
grep -q "^name = \"$WORKER_NAME\"$" "$CFG" || die "config name check failed"
cp "$CFG" "$STATE/wrangler.qa.toml"   # no secrets in it
DB_URL="postgresql://tfai_app:${TFAI_DB_PASSWORD}@${NEON_HOST}:${QA_DB_PORT:-5432}/${DB_NAME}?sslmode=require"
DEPLOY_OUT="$(npx wrangler deploy --config "$CFG" 2>&1)" || { echo "$DEPLOY_OUT" | tail -20; die "deploy failed"; }
printf '%s' "$DB_URL" | npx wrangler secret put DATABASE_URL --config "$CFG" >/dev/null
printf '%s' "$TFAI_CHANNEL_KEY" | npx wrangler secret put TFAI_CHANNEL_KEY --config "$CFG" >/dev/null
printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_ID --config "$CFG" >/dev/null
printf '%s' "not-configured" | npx wrangler secret put GOOGLE_CLIENT_SECRET --config "$CFG" >/dev/null
unset DB_URL
ORIGIN="$(echo "$DEPLOY_OUT" | grep -oE "https://${WORKER_NAME}\.[a-z0-9-]+\.workers\.dev" | head -1)"
VERSION_ID="$(echo "$DEPLOY_OUT" | grep -oiE 'Version ID: *[0-9a-f-]+' | grep -oE '[0-9a-f-]{36}' | head -1)"
[ -n "$ORIGIN" ] || die "deployed, but the workers.dev URL was not found in the output"
echo "Deployed $WORKER_NAME at $ORIGIN (version ${VERSION_ID:-unknown})"
sleep 10

# ---------------------------------------------------------------- 5. checks with tail
step "5/6 Checks (about 1 minute)"
TAIL="$STATE/tail.jsonl"; : > "$TAIL"
npx wrangler tail "$WORKER_NAME" --format json > "$TAIL" 2>/dev/null &
TAIL_PID=$!
sleep 12
HEALTH="$(curl -s -w ' HTTP%{http_code}' "$ORIGIN/healthz" || true)"
REG="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$ORIGIN/register" -H 'content-type: application/json' \
  -d '{"client_name":"tfai-qa-probe","redirect_uris":["https://example.invalid/cb"],"token_endpoint_auth_method":"none"}' || true)"
MCP_UNAUTH="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$ORIGIN/mcp" -H 'content-type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' || true)"
META="$(curl -s -o /dev/null -w '%{http_code}' "$ORIGIN/.well-known/oauth-authorization-server" || true)"
for i in $(seq 1 10); do
  curl -s -o /dev/null "$ORIGIN/healthz?n=$i" || true; curl -s -o /dev/null -X POST "$ORIGIN/mcp" -d '{}' || true
  curl -s -o /dev/null "$ORIGIN/.well-known/oauth-authorization-server" || true; sleep 0.5
done
sleep 15
kill "$TAIL_PID" 2>/dev/null || true; wait "$TAIL_PID" 2>/dev/null || true
OUTCOMES="$(jq -sc '[.[] | select(type=="object" and .outcome) | .outcome] | group_by(.) | map({(.[0]): length}) | add // {}' "$TAIL" 2>/dev/null || echo '{}')"
EVENTS="$(jq -s '[.[] | select(type=="object" and .outcome)] | length' "$TAIL" 2>/dev/null || echo 0)"

# ---------------------------------------------------------------- 6. summary (no secrets)
cd "$REPO"
step "6/6 SUMMARY (paste everything between the lines into the project thread)"
echo "-----8<-----"
echo "TFAI-QA-WORKER-SUMMARY v1"
echo "date_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "release_tag: $TAG ($(git -C "$WT" rev-parse --short HEAD))"
echo "worker: $WORKER_NAME version=${VERSION_ID:-unknown} origin_host=${ORIGIN#https://}"
echo "database: $DB_NAME on the QA project (markers ok); data_class=$(echo "$CONTRACT" | jq -r .data_class) schema_head=$(echo "$CONTRACT" | jq -r .schema_head) deploy_epoch=$(echo "$CONTRACT" | jq -r .deploy_epoch)"
echo "healthz: $HEALTH"
echo "register_http: $REG  mcp_unauthenticated_http: $MCP_UNAUTH  oauth_metadata_http: $META"
echo "tail_events: $EVENTS  outcomes: $OUTCOMES"
echo "-----8<-----"
echo
echo "Secrets stay in $STATE/secrets.env (mode 600). To remove the test Worker later: npx wrangler delete $WORKER_NAME"
