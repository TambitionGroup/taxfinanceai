#!/usr/bin/env bash
# Builder evidence run (C-06; FSD 0.3 §10.3). Required env: TFAI_PG_SUPER_URL (disposable,
# marked test cluster). Creates evidence/runs/<RUN_ID>/ with: environment.json (run ID,
# commit, clean-tree flag, measured server/package versions, exit statuses), test_run.log,
# junit.xml and test_results.json (both carrying the run ID), fresh_install_smoke.log
# (RUN_ID line, SMOKE_OK), run_validation.json and the derived TEST/RTM 0.3 builder status.
# Independent runs (CP-03/CP-05) are recorded only on qa/sprint-NN, never here.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${TFAI_PG_SUPER_URL:?}"
PY="${TFAI_PYTHON:-.venv/bin/python}"
if [ -n "$(git status --porcelain --untracked-files=all)" ]; then echo "working tree not clean; commit first" >&2; exit 2; fi
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$("$PY" -c 'import secrets;print(secrets.token_hex(3))')"
OUT="evidence/runs/$RUN_ID"
if [ -e "$OUT" ]; then echo "run directory $OUT already exists" >&2; exit 2; fi
mkdir -p "$OUT"
export TFAI_RUN_ID="$RUN_ID"
COMMIT="$(git rev-parse HEAD)"
SERVER_VERSION="$(psql "$TFAI_PG_SUPER_URL" -XAtq -c 'SELECT version()')"
SERVER_VERSION_NUM="$(psql "$TFAI_PG_SUPER_URL" -XAtq -c 'SHOW server_version_num')"
SERVER_PORT="$(psql "$TFAI_PG_SUPER_URL" -XAtq -c 'SELECT inet_server_port()')"
SYSTEM_ID="$(psql "$TFAI_PG_SUPER_URL" -XAtq -c 'SELECT system_identifier FROM pg_control_system()')"
env_json() {  # PYTEST_EXIT SMOKE_EXIT POST_CLEAN POST_COMMIT
  "$PY" - "$OUT/environment.json" "$RUN_ID" "$COMMIT" "$SERVER_VERSION" "$SERVER_VERSION_NUM" "$SERVER_PORT" \
    "$SYSTEM_ID" "$1" "$2" "$3" "$4" <<'PY'
import json, os, platform, sys
import django, psycopg
(path, run_id, commit, server, server_num, server_port, system_id,
 pytest_exit, smoke_exit, post_clean, post_commit) = sys.argv[1:]
json.dump({"run_id": run_id, "evidence_class": "BUILDER", "commit": commit, "clean_tree": True,
           "post_run_clean": None if post_clean == "" else post_clean == "true", "post_run_commit": post_commit or None,
           "server_version": server, "server_version_num": server_num, "server_port": server_port,
           "system_identifier": system_id,
           "python": platform.python_version(), "django": django.get_version(), "psycopg": psycopg.__version__,
           "uname": " ".join(platform.uname()[i] for i in (0, 2, 4)),
           "pytest_exit": None if pytest_exit == "" else int(pytest_exit),
           "smoke_exit": None if smoke_exit == "" else int(smoke_exit),
           # H-2 §9 H-07: the database contract the tested commit installs (tool-catalogue digest, schema head)
           "contract_digest": os.environ.get("TFAI_EVIDENCE_CONTRACT_DIGEST") or None,
           "schema_head": int(os.environ["TFAI_EVIDENCE_SCHEMA_HEAD"]) if os.environ.get("TFAI_EVIDENCE_SCHEMA_HEAD") else None},
          open(path, "w"), indent=1)
PY
}
env_json "" "" "" ""
echo "RUN_ID=$RUN_ID commit=$COMMIT"
# Independent pre-run inventory of the FULL test population (no database needed to collect).
TFAI_COLLECT_INVENTORY="$PWD/$OUT/collected_inventory.json" TFAI_SECRET_KEY=collect-only TFAI_DB_USER=tfai_app \
  TFAI_DB_PASSWORD=collect-only TFAI_DB_NAME=tfai_test_main \
  "$PY" -m pytest --collect-only -q -p no:cacheprovider > "$OUT/collect.log" 2>&1 || { echo "collection failed" >&2; exit 2; }
TFAI_RESULTS_JSON="$PWD/$OUT/test_results.json" ops/run_tests.sh -v -p no:cacheprovider --junitxml="$OUT/junit.xml" \
  > "$OUT/test_run.log" 2>&1
STATUS=$?
tail -3 "$OUT/test_run.log"
# H-2 §9 H-07: the contract the tested commit installed, read from the test database before the smoke run resets it
TEST_DB_URL="${TFAI_PG_SUPER_URL%/*}/${TFAI_DB_NAME:-tfai_test_main}"
TFAI_EVIDENCE_CONTRACT_DIGEST="$(psql "$TEST_DB_URL" -XAtq -c 'SELECT tfai_contract_digest()' 2>/dev/null || true)"
TFAI_EVIDENCE_SCHEMA_HEAD="$(psql "$TEST_DB_URL" -XAtq -c 'SELECT schema_head FROM tfai_instance WHERE id = 1' 2>/dev/null || true)"
export TFAI_EVIDENCE_CONTRACT_DIGEST TFAI_EVIDENCE_SCHEMA_HEAD
ops/smoke_fresh_install.sh > "$OUT/fresh_install_smoke.log" 2>&1
SMOKE=$?
echo "pytest_exit=$STATUS smoke_exit=$SMOKE"
# Post-run source identity: nothing but this run's directory may have changed.
POST_COMMIT="$(git rev-parse HEAD)"
if [ -z "$(git status --porcelain --untracked-files=all -- . ":(exclude)$OUT")" ]; then POST_CLEAN=true; else POST_CLEAN=false; fi
env_json "$STATUS" "$SMOKE" "$POST_CLEAN" "$POST_COMMIT"
"$PY" -I tools/validate_run.py "$OUT" > /dev/null || exit 2
"$PY" -I tools/derive_test_status.py "$OUT" | tee "$OUT/derived_status.json"
