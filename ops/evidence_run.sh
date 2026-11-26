#!/usr/bin/env bash
# Evidence run: clean tree required; fresh database; full suite; logs, JUnit XML,
# per-test-ID JSON; derived TEST/RTM 0.2. Required env: TFAI_PG_SUPER_URL.
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-evidence}"
mkdir -p "$OUT"
if [ -n "$(git status --porcelain)" ]; then echo "working tree not clean; commit first" >&2; exit 2; fi
COMMIT="$(git rev-parse HEAD)"
PY="${TFAI_PYTHON:-.venv/bin/python}"
{
  echo "tested_commit=$COMMIT"
  echo "date=$(date --iso-8601=seconds)"
  echo "python=$("$PY" -c 'import sys;print(sys.version.split()[0])')"
  "$PY" -c 'import django,psycopg;print("django="+django.get_version());print("psycopg="+psycopg.__version__)'
  echo "postgres_server=$(psql "$TFAI_PG_SUPER_URL" -XAtc 'select version()')"
  echo "uname=$(uname -srm)"
} > "$OUT/test_environment.txt"
export TFAI_RESULTS_JSON="$PWD/$OUT/test_results.json"
ops/run_tests.sh -v -p no:cacheprovider --junitxml="$OUT/junit.xml" > "$OUT/test_run.log" 2>&1
STATUS=$?
echo "exit_status=$STATUS" >> "$OUT/test_environment.txt"
tail -3 "$OUT/test_run.log"
echo "exit_status=$STATUS"
ops/smoke_fresh_install.sh > "$OUT/fresh_install_smoke.log" 2>&1
SMOKE=$?
echo "smoke_exit_status=$SMOKE" >> "$OUT/test_environment.txt"
echo "smoke_exit_status=$SMOKE"
"$PY" tools/derive_test_status.py "$OUT/test_results.json" "$COMMIT" docs "$OUT/fresh_install_smoke.log" | tee "$OUT/derived_status.json"
[ $STATUS -eq 0 ] && [ $SMOKE -eq 0 ]
