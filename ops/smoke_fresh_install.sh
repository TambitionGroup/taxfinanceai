#!/usr/bin/env bash
# T12-01 fresh-install smoke following README §2-§4: new venv from hash locks,
# new database, Operator bootstrap, runserver on 127.0.0.1, HTTP checks.
# Required env: TFAI_PG_SUPER_URL, TFAI_DB_PORT. Optional: TFAI_DB_NAME
# (default tfai_test_smoke), TFAI_RUN_ID (evidence run), TFAI_SMOKE_HTTP_PORT.
# C-04: resets the disposable test cluster (marker AND tfai_test_* name, checked
# first). C-05: cleanup terminates only the validated server PID it started.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ops/test_cluster_guard.sh
source ops/test_cluster_guard.sh
# shellcheck source=ops/lib_server.sh
source ops/lib_server.sh
DB="${TFAI_DB_NAME:-tfai_test_smoke}"
export TFAI_DB_NAME="$DB" TFAI_DB_HOST="${TFAI_DB_HOST:-127.0.0.1}"
tfai_require_disposable "$DB"
echo "RUN_ID=${TFAI_RUN_ID:-adhoc}"
echo "COMMIT=$(git rev-parse HEAD 2>/dev/null || echo unknown)"
PYBIN="${TFAI_BASE_PYTHON:-python3.12}"
WORK="$(mktemp -d)"
PORT="${TFAI_SMOKE_HTTP_PORT:-8765}"
trap 'rc=$?; [ $rc -ne 0 ] && [ -f "$WORK/server.log" ] && { echo "--- server.log"; tail -20 "$WORK/server.log"; }; tfai_server_cleanup; rm -rf "$WORK"' EXIT
step() { echo "== $*"; }
# Test seam (T12-10): fail before the server starts and before any cluster change.
if [ "${TFAI_SMOKE_FAIL_AT:-}" = before_server ]; then echo "SMOKE_INJECTED_FAILURE before_server" >&2; exit 1; fi
tfai_harness_lock
step "fresh venv from requirements.lock (--require-hashes)"
"$PYBIN" -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install -q --require-hashes -r requirements.lock
"$WORK/venv/bin/python" -c 'import django,psycopg;print("django",django.get_version(),"psycopg",psycopg.__version__)'
rnd() { "$WORK/venv/bin/python" -c 'import secrets;print(secrets.token_urlsafe(24))'; }
export TFAI_DB_NAME="$DB" TFAI_PYTHON="$WORK/venv/bin/python"
export TFAI_SECRET_KEY="$(rnd)" TFAI_OPERATOR_DB_PASSWORD="$(rnd)" TFAI_DB_PASSWORD="$(rnd)"
export TFAI_BLOB_ROOT="$WORK/blobs"   # S02R-04: created by install_local.sh; survives the server restart below
step "reset disposable test cluster"
tfai_reset_cluster
step "install_local.sh"
ops/install_local.sh
# S01R-06-R: bind this smoke run to the cluster and database it actually installed into.
echo "TARGET database=$(psql "${TFAI_PG_SUPER_URL%/postgres}/$DB" -XAtq -v ON_ERROR_STOP=1 -c 'SELECT current_database()') system_identifier=$(psql "$TFAI_PG_SUPER_URL" -XAtq -v ON_ERROR_STOP=1 -c 'SELECT system_identifier FROM pg_control_system()')"
step "operator bootstrap + synthetic account + entitlement"
rnd > "$WORK/first.pw"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
"$TFAI_PYTHON" manage.py tfai_bootstrap --email smoke-first@synthetic.invalid --password-file "$WORK/first.pw"
"$TFAI_PYTHON" manage.py tfai_entitlement --email smoke-first@synthetic.invalid --grant COMPANY_CREATE
if "$TFAI_PYTHON" manage.py tfai_bootstrap --email again@synthetic.invalid --password-file "$WORK/first.pw" 2>"$WORK/err"; then
  echo "FAIL: second bootstrap accepted"; exit 1; fi
grep -q E-BOOT-EXISTS "$WORK/err" && echo "second bootstrap refused: E-BOOT-EXISTS"
step "runserver 127.0.0.1:$PORT (runtime env without operator credentials; guarded by tfai.E003/E004)"
tfai_server_start 127.0.0.1 "$PORT" "$WORK/server.log"
tfai_server_wait_healthy
check() { local path=$1 want=$2; local got; got=$(curl -s -o "$WORK/body" -w '%{http_code}' "http://127.0.0.1:$PORT$path");
  echo "GET $path -> $got (want $want)"; [ "$got" = "$want" ]; }
check /healthz 200; cat "$WORK/body"; echo
check /accounts/login/ 200
check /admin/ 404
check /companies/ 302
step "login as bootstrapped user and create a company over HTTP"
JAR="$WORK/jar"; curl -s -c "$JAR" -b "$JAR" -o "$WORK/login.html" "http://127.0.0.1:$PORT/accounts/login/"
CSRF=$(awk '$6=="csrftoken"{print $7}' "$JAR")
code=$(curl -s -c "$JAR" -b "$JAR" -o /dev/null -w '%{http_code}' -H "Referer: http://127.0.0.1:$PORT/accounts/login/" \
  --data-urlencode "csrfmiddlewaretoken=$CSRF" --data-urlencode "username=smoke-first@synthetic.invalid" \
  --data-urlencode "password=$(cat "$WORK/first.pw")" "http://127.0.0.1:$PORT/accounts/login/")
echo "POST /accounts/login/ -> $code (want 302)"; [ "$code" = 302 ]
CSRF=$(awk '$6=="csrftoken"{print $7}' "$JAR")
loc=$(curl -s -c "$JAR" -b "$JAR" -o /dev/null -w '%{redirect_url}' -H "Referer: http://127.0.0.1:$PORT/companies/new/" \
  --data-urlencode "csrfmiddlewaretoken=$CSRF" --data-urlencode "legal_name=Smoke Synthetic Ltd" --data-urlencode "mode=SELF" \
  "http://127.0.0.1:$PORT/companies/new/")
echo "POST /companies/new/ -> $loc"
case "$loc" in */c/*/) ;; *) echo "FAIL: no company redirect"; exit 1;; esac
curl -s -b "$JAR" "$loc" | grep -q "Smoke Synthetic Ltd" && echo "company page shows company: OK"
step "upload a synthetic source, download it, restart the server, download it again (S02R-04 native restart)"
printf 'date,description,amount\n2026-07-01,Smoke synthetic,1.00\n' > "$WORK/smoke.csv"
CSRF=$(awk '$6=="csrftoken"{print $7}' "$JAR")
src=$(curl -s -c "$JAR" -b "$JAR" -o /dev/null -w '%{redirect_url}' -H "Referer: ${loc}sources/" \
  --form-string "csrfmiddlewaretoken=$CSRF" -F "file=@$WORK/smoke.csv;filename=smoke.csv" "${loc}sources/")
echo "POST ${loc}sources/ -> $src"
case "$src" in */sources/*/) ;; *) echo "FAIL: no source redirect"; exit 1;; esac
download() { curl -s -b "$JAR" -o "$WORK/$1" -w '%{http_code}' "${src}download"; }
same() { [ "$(download "$1")" = 200 ] && cmp -s "$WORK/smoke.csv" "$WORK/$1"; }
if same dl1.csv; then echo "download before restart: byte-identical"; else echo "FAIL: download before restart"; exit 1; fi
tfai_server_cleanup
tfai_server_start 127.0.0.1 "$PORT" "$WORK/server2.log"
tfai_server_wait_healthy
if same dl2.csv; then echo "download after restart: byte-identical"; else echo "FAIL: download after restart"; exit 1; fi
if find "$TFAI_BLOB_ROOT" -type f -name '[0-9a-f]*' | grep -q .; then echo "blob stored under TFAI_BLOB_ROOT: OK"
else echo "FAIL: no blob under TFAI_BLOB_ROOT"; exit 1; fi
step "listening sockets on port $PORT (expect 127.0.0.1 only)"
"$TFAI_PYTHON" - "$PORT" <<'PY'
import socket, sys
port = int(sys.argv[1]); found = []
for path, fam in (("/proc/net/tcp", socket.AF_INET), ("/proc/net/tcp6", socket.AF_INET6)):
    try:
        lines = open(path).read().splitlines()[1:]
    except FileNotFoundError:
        continue
    for line in lines:
        local, state = line.split()[1], line.split()[3]
        addr, p = local.split(":")
        if state != "0A" or int(p, 16) != port:
            continue
        raw = bytes.fromhex(addr)
        # /proc/net/tcp*: each 32-bit word is printed in host (little-endian) order.
        ip = socket.inet_ntop(fam, b"".join(raw[i:i + 4][::-1] for i in range(0, len(raw), 4)))
        found.append(ip)
print("LISTEN", found)
sys.exit(0 if found and all(ip in ("127.0.0.1", "::1") for ip in found) else 1)
PY
echo "SMOKE_OK"
