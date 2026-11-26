#!/usr/bin/env python3
"""Validate one evidence run directory (C-06; FSD 0.3 §10.3 rules 1-5; QA-S01-009).

A run is valid only if every input was produced by **this** run and nothing
failed. The validator refuses (exit 2, one reason per line):

* a missing input file (environment, results JSON, JUnit XML, test log, smoke log);
* a run ID that differs between the directory name, the environment record,
  the results JSON, the JUnit XML and the smoke log (stale or foreign file);
* a commit that differs between the environment record and the results JSON,
  or a dirty working tree at run start;
* missing measured versions (``SELECT version()``, Python, Django, psycopg);
* a non-zero pytest or smoke exit status, any failed/errored test, any setup
  or teardown error, JUnit failures/errors, or a smoke log without SMOKE_OK.

On success it writes ``run_validation.json`` (inputs with SHA-256, measured
environment) and prints it. Usage: ``validate_run.py RUN_DIR``.
"""
import hashlib
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

INPUTS = {
    "environment": "environment.json",
    "results": "test_results.json",
    "junit": "junit.xml",
    "test_log": "test_run.log",
    "smoke_log": "fresh_install_smoke.log",
}
VERSION_KEYS = ("server_version", "python", "django", "psycopg")
RUN_ID_RE = re.compile(r"^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$")


class RunInvalid(Exception):
    def __init__(self, reasons):
        super().__init__("; ".join(reasons))
        self.reasons = reasons


def _sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _load_json(path, reasons, label):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        reasons.append(f"{label}: unreadable ({exc.__class__.__name__})")
        return None


def validate(run_dir):
    run_dir = Path(run_dir)
    reasons = []
    paths = {k: run_dir / v for k, v in INPUTS.items()}
    for key, path in paths.items():
        if not path.is_file():
            reasons.append(f"missing input: {path.name}")
    if reasons:
        raise RunInvalid(reasons)

    run_id = run_dir.name
    if not RUN_ID_RE.match(run_id):
        reasons.append(f"run directory name {run_id!r} is not a run ID")
    env = _load_json(paths["environment"], reasons, "environment.json") or {}
    res = _load_json(paths["results"], reasons, "test_results.json") or {}

    # Run identity: every input must carry this run's ID.
    if env.get("run_id") != run_id:
        reasons.append(f"environment.json run_id {env.get('run_id')!r} != {run_id!r}")
    if res.get("run") != run_id:
        reasons.append(f"test_results.json run {res.get('run')!r} != {run_id!r} (stale or foreign results)")
    try:
        junit = ET.parse(paths["junit"]).getroot()
        props = {p.get("name"): p.get("value") for p in junit.iter("property")}
        if props.get("run_id") != run_id:
            reasons.append(f"junit.xml run_id {props.get('run_id')!r} != {run_id!r}")
        suites = [junit] if junit.tag == "testsuite" else list(junit.iter("testsuite"))
        tests = sum(int(s.get("tests", 0)) for s in suites)
        bad = sum(int(s.get("failures", 0)) + int(s.get("errors", 0)) for s in suites)
        if tests == 0:
            reasons.append("junit.xml records no tests")
        if bad:
            reasons.append(f"junit.xml records {bad} failure(s)/error(s)")
    except ET.ParseError:
        reasons.append("junit.xml unreadable")
    smoke = paths["smoke_log"].read_text(encoding="utf-8", errors="replace").splitlines()
    if f"RUN_ID={run_id}" not in smoke:
        reasons.append("smoke log does not belong to this run (RUN_ID line missing or different)")
    if not smoke or smoke[-1].strip() != "SMOKE_OK":
        reasons.append("smoke log does not end with SMOKE_OK")

    # Source state and measured environment.
    commit = env.get("commit", "")
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""):
        reasons.append("environment.json commit missing or not a full SHA")
    if res.get("commit") != commit:
        reasons.append(f"test_results.json commit {res.get('commit')!r} != environment commit")
    if env.get("clean_tree") is not True:
        reasons.append("working tree was not clean at run start")
    for key in VERSION_KEYS:
        if not env.get(key):
            reasons.append(f"measured version missing: {key}")
    if env.get("server_version") and not str(env["server_version"]).startswith("PostgreSQL "):
        reasons.append("server_version is not a measured SELECT version() string")

    # Outcomes.
    if env.get("pytest_exit") != 0 or res.get("exitstatus") != 0:
        reasons.append(f"pytest exit status {env.get('pytest_exit')}/{res.get('exitstatus')} is not 0")
    if env.get("smoke_exit") != 0:
        reasons.append(f"smoke exit status {env.get('smoke_exit')} is not 0")
    results = res.get("results") or []
    if not results:
        reasons.append("test_results.json records no tests")
    for r in results:
        if r.get("outcome") != "passed":
            reasons.append(f"{r.get('when', 'call')} {r.get('outcome')}: {r.get('nodeid')}")

    if reasons:
        raise RunInvalid(reasons)
    summary = {
        "run_id": run_id,
        "evidence_class": env.get("evidence_class", "BUILDER"),
        "commit": commit,
        "clean_tree": True,
        "measured": {k: env[k] for k in VERSION_KEYS + ("server_version_num",) if k in env},
        "tests_passed": sum(1 for r in results if r.get("when", "call") == "call"),
        "inputs": {INPUTS[k]: _sha256(p) for k, p in paths.items()},
    }
    return summary


def main(argv):
    if len(argv) != 2:
        sys.exit("usage: validate_run.py RUN_DIR")
    run_dir = Path(argv[1])
    try:
        summary = validate(run_dir)
    except RunInvalid as exc:
        print("RUN_INVALID", file=sys.stderr)
        for r in exc.reasons:
            print(f"- {r}", file=sys.stderr)
        sys.exit(2)
    (run_dir / "run_validation.json").write_text(json.dumps(summary, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main(sys.argv)
