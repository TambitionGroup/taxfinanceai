#!/usr/bin/env python3
"""Derive TEST/RTM 0.3 builder status from one validated evidence run (C-06).

Usage: derive_test_status.py RUN_DIR

* Refuses unless ``validate_run.validate(RUN_DIR)`` accepts the run (missing,
  stale, foreign or failed inputs; dirty tree; unmeasured versions).
* Refuses if the repository HEAD differs from the tested commit (the TEST 0.3
  rows used must be the ones that were tested) or if the results reference a
  test ID with no TEST 0.3 row.
* PASS: every executed test carrying the ID passed; FAIL otherwise (a valid run
  has no failures, so FAIL cannot occur here). IDs not executed keep their
  previous status and are counted as carried.
* The PostgreSQL version is taken from the run's measured ``SELECT version()``.

Writes RUN_DIR/TFAI_TEST_MVP_0.3_builder_derived.csv and
RUN_DIR/TFAI_RTM_MVP_0.3_builder_derived.csv; the approved docs/ baseline is
never modified. Prints a JSON summary including the alpha-exit count (all
ALPHA-phase P0 assertions PASS on one commit).
"""
import csv
import json
import re
import subprocess
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
import validate_run  # noqa: E402

TEST_03 = ROOT / "docs" / "TFAI_TEST_MVP_0.3_Candidate.csv"
RTM_03 = ROOT / "docs" / "TFAI_RTM_MVP_0.3_Candidate.csv"


def fail(msg):
    print(f"DERIVATION_REFUSED: {msg}", file=sys.stderr)
    sys.exit(2)


def main(argv):
    if len(argv) != 2:
        sys.exit("usage: derive_test_status.py RUN_DIR")
    run_dir = Path(argv[1])
    try:
        summary = validate_run.validate(run_dir)
    except validate_run.RunInvalid as exc:
        fail("run is not valid evidence:\n" + "\n".join(f"- {r}" for r in exc.reasons))
    commit = summary["commit"]
    head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    if head != commit:
        fail(f"repository HEAD {head[:12]} differs from tested commit {commit[:12]}")
    m = re.match(r"PostgreSQL (\S+)", summary["measured"]["server_version"])
    server = f"PostgreSQL {m.group(1)}" if m else summary["measured"]["server_version"]
    results = json.loads((run_dir / "test_results.json").read_text(encoding="utf-8"))["results"]

    by_tid = defaultdict(list)
    for r in results:
        for tid in r["tids"]:
            by_tid[tid].append(r)
    rows = list(csv.DictReader(TEST_03.open(encoding="utf-8")))
    fields = list(rows[0].keys())
    known = {r["Test_ID"] for r in rows}
    unknown = sorted(set(by_tid) - known)
    if unknown:
        fail(f"results reference IDs with no TEST 0.3 row: {unknown}")

    suffix = f" (builder run {summary['run_id']}, commit {commit[:12]}, {server})"
    status, carried = {}, []
    for row in rows:
        tid = row["Test_ID"]
        runs = [r for r in by_tid.get(tid, []) if r.get("when", "call") == "call"]
        if runs:
            failed = [r for r in runs if r["outcome"] != "passed"]
            st = "FAIL" if failed else "PASS"
            row["Execution_Status"] = st
            row["Actual_Result"] = f"{st}: {len(runs) - len(failed)}/{len(runs)} tests passed{suffix}"
            row["Evidence_Commit"] = commit
        elif row["Execution_Status"] not in ("NOT_EXECUTED", "BLOCKED"):
            carried.append(tid)
        status[tid] = row["Execution_Status"]
    out_test = run_dir / "TFAI_TEST_MVP_0.3_builder_derived.csv"
    with out_test.open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=fields, lineterminator="\n")
        w.writeheader()
        w.writerows(rows)

    rtm = list(csv.DictReader(RTM_03.open(encoding="utf-8")))
    rfields = list(rtm[0].keys())
    for r in rtm:
        refs = [x for x in r["Test_Assertion_Refs"].split(";") if x]
        if any(status.get(x, "NOT_EXECUTED") != "NOT_EXECUTED" for x in refs):
            r["Execution_Status"] = ";".join(f"{x}:{status.get(x, 'NOT_EXECUTED')}" for x in refs)
    with (run_dir / "TFAI_RTM_MVP_0.3_builder_derived.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=rfields, lineterminator="\n")
        w.writeheader()
        w.writerows(rtm)

    alpha_p0 = [r for r in rows if r.get("Phase") == "ALPHA" and r["Priority"] == "P0"]
    print(json.dumps({
        "run_id": summary["run_id"], "evidence_class": summary["evidence_class"], "tested_commit": commit,
        "server": server, "status_counts": dict(Counter(status.values())),
        "executed_ids": sorted(by_tid), "carried_without_execution": carried,
        "alpha_exit_p0": {"pass": sum(r["Execution_Status"] == "PASS" for r in alpha_p0), "total": len(alpha_p0)},
    }, indent=1))


if __name__ == "__main__":
    main(sys.argv)
