#!/usr/bin/env python3
"""Derive TEST/RTM 0.3 builder status from one validated evidence run (C-06).

Usage: derive_test_status.py RUN_DIR

* Refuses unless ``validate_run.validate(RUN_DIR)`` accepts the run (missing,
  stale, foreign or failed inputs; dirty tree; unmeasured versions).
* Refuses if the repository HEAD differs from the tested commit (the TEST 0.3
  rows used must be the ones that were tested) or if the results reference a
  test ID with no TEST 0.3 row.
* Coverage (S01R-07, S01R-07-R): tests/coverage_declarations.csv is validated
  first. Test_ID unique and present in TEST 0.3; Coverage in {FULL, PARTIAL};
  Expected_Cases a non-empty list of pytest test functions
  (path::function, every parametrised instance counts); FULL has no deferred
  subpredicate, PARTIAL names one. Invalid, unknown or duplicate declarations,
  executed IDs without a declaration, or a run case tagged with an ID but not
  among its Expected_Cases (mislabelled coverage) refuse the derivation.
  PASS requires FULL and every expected case executed in this run with every
  instance passed. A declared PARTIAL, an expected case missing from the run,
  or an env_optional skip gives PARTIAL. One passed test alone never promotes
  an assertion. IDs not executed keep their previous status and are counted as
  carried.
* Alpha gate: only rows whose PASS is evidenced by this run's commit count.
  Historical PASS rows not re-executed are reported separately and not counted.
* T12-01.1 is linked to the run's fresh-install smoke log (validated SMOKE_OK)
  by name and SHA-256.
* The approved oracle is preserved: only Execution_Status, Actual_Result and
  Evidence_Commit may differ from docs/ (asserted).
* The PostgreSQL version is taken from the run's measured ``SELECT version()``.

Writes RUN_DIR/TFAI_TEST_MVP_0.3_builder_derived.csv and
RUN_DIR/TFAI_RTM_MVP_0.3_builder_derived.csv; the approved docs/ baseline is
never modified. Prints a JSON summary including the alpha-exit count (all
ALPHA-phase P0 assertions PASS on one commit).

``derive(run_dir, summary, root)`` is the derivation itself, without writing; the
release record (ops/release_record.py, REV-014 R14-B02) re-derives with it and
requires the run's derived files to be byte-identical (``render``).
"""
import csv
import io
import json
import re
import subprocess
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
import validate_run  # noqa: E402

TEST_03 = Path("docs") / "TFAI_TEST_MVP_0.3_Candidate.csv"
RTM_03 = Path("docs") / "TFAI_RTM_MVP_0.3_Candidate.csv"
COVERAGE = Path("tests") / "coverage_declarations.csv"
STATUS_COLUMNS = {"Execution_Status", "Actual_Result", "Evidence_Commit"}
TEST_OUT = "TFAI_TEST_MVP_0.3_builder_derived.csv"
RTM_OUT = "TFAI_RTM_MVP_0.3_builder_derived.csv"


class DerivationRefused(Exception):
    pass


def case_of(nodeid):
    """Test function of a node ID: parametrised instances count towards their function."""
    return re.sub(r"\[.*\]$", "", nodeid)


def load_declarations(known_ids, root=ROOT):
    rows = list(csv.DictReader((Path(root) / COVERAGE).open(encoding="utf-8")))
    expected_fields = ["Test_ID", "Coverage", "Expected_Cases", "Executed_Subpredicates", "Deferred_Subpredicates"]
    if not rows or list(rows[0].keys()) != expected_fields:
        fail(f"coverage declarations must have exactly the columns {expected_fields}")
    out = {}
    for r in rows:
        tid = r["Test_ID"]
        if tid in out:
            fail(f"duplicate coverage declaration: {tid}")
        if tid not in known_ids:
            fail(f"coverage declaration for an ID with no TEST 0.3 row: {tid}")
        if r["Coverage"] not in ("FULL", "PARTIAL"):
            fail(f"{tid}: Coverage must be FULL or PARTIAL, not {r['Coverage']!r}")
        cases = [c for c in r["Expected_Cases"].split(";") if c]
        if not cases or any(not re.fullmatch(r"tests/[a-z0-9_/]+\.py::[A-Za-z0-9_]+", c) for c in cases):
            fail(f"{tid}: Expected_Cases must list path::function test cases")
        if not r["Executed_Subpredicates"].strip():
            fail(f"{tid}: Executed_Subpredicates must be stated")
        if (r["Coverage"] == "PARTIAL") != bool(r["Deferred_Subpredicates"].strip()):
            fail(f"{tid}: PARTIAL must name its deferred subpredicates and FULL must name none")
        out[tid] = dict(r, cases=cases)
    return out


def fail(msg):
    raise DerivationRefused(msg)


def render(fields, rows):
    """The CSV text the derivation writes for ``rows``."""
    out = io.StringIO()
    w = csv.DictWriter(out, fieldnames=fields, lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
    return out.getvalue()


def derive(run_dir, summary, root=ROOT):
    """TEST/RTM 0.3 builder status of a validated run (``summary`` from validate_run.validate), against the TEST/RTM
    0.3 baseline and coverage declarations of ``root``. Returns (files, report): files maps each derived file name to
    its CSV text; report is the JSON summary. Raises DerivationRefused."""
    root, run_dir = Path(root), Path(run_dir)
    commit = summary["commit"]
    m = re.match(r"PostgreSQL (\S+)", summary["measured"]["server_version"])
    server = f"PostgreSQL {m.group(1)}" if m else summary["measured"]["server_version"]
    results = json.loads((run_dir / "test_results.json").read_text(encoding="utf-8"))["results"]

    by_tid = defaultdict(list)
    for r in results:
        for tid in r["tids"]:
            by_tid[tid].append(r)
    rows = list(csv.DictReader((root / TEST_03).open(encoding="utf-8")))
    fields = list(rows[0].keys())
    known = {r["Test_ID"] for r in rows}
    unknown = sorted(set(by_tid) - known)
    if unknown:
        fail(f"results reference IDs with no TEST 0.3 row: {unknown}")

    declared = load_declarations(known, root)
    undeclared = sorted(set(by_tid) - set(declared))
    if undeclared:
        fail(f"executed IDs without a coverage declaration: {undeclared}")
    for tid, runs_of_tid in by_tid.items():
        mislabelled = sorted({case_of(r["nodeid"]) for r in runs_of_tid} - set(declared[tid]["cases"]))
        if mislabelled:
            fail(f"{tid}: run cases tagged but not declared in Expected_Cases: {mislabelled}")
    original = {r["Test_ID"]: dict(r) for r in rows}
    smoke_sha = summary["inputs"]["fresh_install_smoke.log"][:16]
    suffix = f" (builder run {summary['run_id']}, commit {commit[:12]}, {server})"
    status, carried = {}, []
    for row in rows:
        tid = row["Test_ID"]
        runs = [r for r in by_tid.get(tid, []) if r.get("when", "call") in ("call", "setup")]
        if runs:
            passed = [r for r in runs if r["outcome"] == "passed"]
            skipped = [r for r in runs if r["outcome"] == "skipped"]
            failed = [r for r in runs if r["outcome"] not in ("passed", "skipped")]
            decl = declared[tid]
            missing = sorted(set(decl["cases"]) - {case_of(r["nodeid"]) for r in passed})
            if failed:
                st = "FAIL"
            elif decl["Coverage"] == "PARTIAL" or skipped or missing:
                st = "PARTIAL"
            else:
                st = "PASS"
            detail = f"{st}: {len(passed)}/{len(runs)} tests passed; {len(decl['cases']) - len(missing)}/" \
                     f"{len(decl['cases'])} expected cases complete"
            if missing:
                detail += f"; expected cases not passed in this run: {';'.join(missing)}"
            if skipped:
                detail += f"; {len(skipped)} env_optional test(s) not executed here"
            detail += f"; executed: {decl['Executed_Subpredicates']}"
            if decl["Deferred_Subpredicates"]:
                detail += f"; NOT covered: {decl['Deferred_Subpredicates']}"
            if tid == "T12-01.1":
                detail += f"; fresh-install smoke SMOKE_OK (fresh_install_smoke.log sha256 {smoke_sha})"
            row["Execution_Status"] = st
            row["Actual_Result"] = detail + suffix
            row["Evidence_Commit"] = commit
        elif row["Execution_Status"] not in ("NOT_EXECUTED", "BLOCKED"):
            carried.append(tid)
        status[tid] = row["Execution_Status"]
    for row in rows:  # approved oracle preserved
        changed = {k for k in fields if row[k] != original[row["Test_ID"]][k]} - STATUS_COLUMNS
        if changed:
            fail(f"derivation would change approved columns {sorted(changed)} of {row['Test_ID']}")
    rtm = list(csv.DictReader((root / RTM_03).open(encoding="utf-8")))
    rfields = list(rtm[0].keys())
    for r in rtm:
        refs = [x for x in r["Test_Assertion_Refs"].split(";") if x]
        if any(status.get(x, "NOT_EXECUTED") != "NOT_EXECUTED" for x in refs):
            r["Execution_Status"] = ";".join(f"{x}:{status.get(x, 'NOT_EXECUTED')}" for x in refs)

    alpha_p0 = [r for r in rows if r.get("Phase") == "ALPHA" and r["Priority"] == "P0"]
    current = [r for r in alpha_p0 if r["Execution_Status"] == "PASS" and r["Evidence_Commit"] == commit]
    historical = sorted(r["Test_ID"] for r in alpha_p0 if r["Execution_Status"] == "PASS" and r["Evidence_Commit"] != commit)
    report = {
        "run_id": summary["run_id"], "evidence_class": summary["evidence_class"], "tested_commit": commit,
        "server": server, "status_counts": dict(Counter(status.values())),
        "executed_ids": sorted(by_tid), "carried_without_execution": carried,
        "alpha_exit_p0": {"pass_this_commit": len(current),
                          "partial": sorted(r["Test_ID"] for r in alpha_p0 if r["Execution_Status"] == "PARTIAL"),
                          "historical_pass_not_counted": historical,
                          "total": len(alpha_p0)},
    }
    return {TEST_OUT: render(fields, rows), RTM_OUT: render(rfields, rtm)}, report


def main(argv):
    if len(argv) != 2:
        sys.exit("usage: derive_test_status.py RUN_DIR")
    run_dir = Path(argv[1])
    try:
        try:
            summary = validate_run.validate(run_dir)
        except validate_run.RunInvalid as exc:
            fail("run is not valid evidence:\n" + "\n".join(f"- {r}" for r in exc.reasons))
        commit = summary["commit"]
        head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
        if head != commit:
            fail(f"repository HEAD {head[:12]} differs from tested commit {commit[:12]}")
        files, report = derive(run_dir, summary)
    except DerivationRefused as exc:
        print(f"DERIVATION_REFUSED: {exc}", file=sys.stderr)
        sys.exit(2)
    for name, text in files.items():
        (run_dir / name).write_text(text, encoding="utf-8", newline="")
    print(json.dumps(report, indent=1))


if __name__ == "__main__":
    main(sys.argv)
