#!/usr/bin/env python3
"""Validate one evidence run directory (C-06; REV-CHATGPT-006 S01R-06; FSD 0.3 §10.3).

A run is valid only if every input was produced by **this** run, against the
measured target, from an unchanged clean tree, and every collected test is
accounted for exactly once. The validator refuses (exit 2, one reason per line):

Identity and provenance
* a missing input (environment, results JSON, JUnit XML, test log, smoke log);
* a run ID or commit that differs between any of: directory name, environment
  record, results JSON, collection inventory, JUnit properties (run_id AND
  commit), test-log banner, smoke log;
* evidence class other than BUILDER (independent evidence lives on qa/sprint-NN);
* a dirty tree at run start, or a changed tree or HEAD after the run.

Target
* unmeasured versions, a server major version other than PostgreSQL 17, or a
  runtime-connection measurement (database, role, port, version, cluster
  system identifier) that differs from the environment record or is not
  tfai_app on a tfai_test_* database; a smoke TARGET line naming another
  cluster or a non-test database.

Completeness and outcomes
* an execution scope other than FULL (paths, -k, -m, deselection, --lf, -x);
* collected node IDs or their test-ID markers differing from the independent
  pre-run collection inventory (a mutually consistent subset is refused);
* duplicate collected node IDs or result records; a collected test without a
  result, or a result for a test that was not collected;
* a failed/errored test, a setup/teardown error, or a skip without an
  env_optional marker;
* JUnit test cases that do not match the collected node IDs one-to-one, suite
  totals that differ from the cases, JUnit failures/errors, or a per-case
  outcome (passed/skipped) that differs from the results JSON in either direction;
* a test-log summary whose counts differ from the results, or that reports
  failures/errors;
* non-zero pytest or smoke exit status, or a smoke log without SMOKE_OK.

On success it writes ``run_validation.json`` and prints it. Usage: ``validate_run.py RUN_DIR``.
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
    "inventory": "collected_inventory.json",
}
VERSION_KEYS = ("server_version", "python", "django", "psycopg")
RUN_ID_RE = re.compile(r"^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$")
SUMMARY_RE = re.compile(r"^=+ (?P<body>.*) in [0-9.]+s(?: \([0-9:]+\))? =+$")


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
        reasons.append(f"{label}: unreadable or truncated ({exc.__class__.__name__})")
        return None


def junit_nodeid(case):
    """pytest JUnit (xunit2) classname 'tests.test_x' + name 'test_y[p]' -> 'tests/test_x.py::test_y[p]'."""
    cls = case.get("classname", "")
    parts = cls.split(".")
    for i in range(len(parts), 0, -1):  # module path ends where a class part (CamelCase) would begin
        if all(not p[:1].isupper() for p in parts[:i]):
            mod, klass = parts[:i], parts[i:]
            break
    else:
        mod, klass = parts, []
    return "/".join(mod) + ".py::" + "::".join(klass + [case.get("name", "")])


def _summary_counts(log_lines):
    for line in reversed(log_lines):
        m = SUMMARY_RE.match(line.strip())
        if m:
            counts = {}
            for part in m.group("body").split(", "):
                n, _, word = part.partition(" ")
                if n.isdigit():
                    counts[word.rstrip("s") if word != "passed" else word] = int(n)
            return counts
    return None


def validate(run_dir):
    run_dir = Path(run_dir)
    reasons = []
    paths = {k: run_dir / v for k, v in INPUTS.items()}
    for path in paths.values():
        if not path.is_file():
            reasons.append(f"missing input: {path.name}")
    if reasons:
        raise RunInvalid(reasons)

    run_id = run_dir.name
    if not RUN_ID_RE.match(run_id):
        reasons.append(f"run directory name {run_id!r} is not a run ID")
    env = _load_json(paths["environment"], reasons, "environment.json") or {}
    res = _load_json(paths["results"], reasons, "test_results.json") or {}
    commit = env.get("commit", "")

    # ---- identity and provenance
    if env.get("run_id") != run_id:
        reasons.append(f"environment.json run_id {env.get('run_id')!r} != {run_id!r}")
    if res.get("run") != run_id:
        reasons.append(f"test_results.json run {res.get('run')!r} != {run_id!r} (stale or foreign results)")
    if env.get("evidence_class") != "BUILDER":
        reasons.append(f"evidence_class {env.get('evidence_class')!r} is not BUILDER")
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""):
        reasons.append("environment.json commit missing or not a full SHA")
    if res.get("commit") != commit:
        reasons.append(f"test_results.json commit {res.get('commit')!r} != environment commit")
    if env.get("clean_tree") is not True:
        reasons.append("working tree was not clean at run start")
    if env.get("post_run_clean") is not True:
        reasons.append("working tree changed during the run")
    if env.get("post_run_commit") != commit:
        reasons.append(f"HEAD after the run {env.get('post_run_commit')!r} != tested commit")
    log = paths["test_log"].read_text(encoding="utf-8", errors="replace").splitlines()
    if f"TFAI_RUN_ID={run_id} COMMIT={commit}" not in [l.strip() for l in log]:
        reasons.append("test_run.log banner does not bind this run ID and commit (stale or foreign log)")
    inv = _load_json(paths["inventory"], reasons, "collected_inventory.json") or {}
    if inv.get("run") != run_id or inv.get("commit") != commit:
        reasons.append("collected_inventory.json does not belong to this run and commit")
    smoke = paths["smoke_log"].read_text(encoding="utf-8", errors="replace").splitlines()
    if f"RUN_ID={run_id}" not in smoke or f"COMMIT={commit}" not in smoke:
        reasons.append("smoke log does not belong to this run (RUN_ID/COMMIT lines missing or different)")
    if not smoke or smoke[-1].strip() != "SMOKE_OK":
        reasons.append("smoke log does not end with SMOKE_OK")
    sysid = str(env.get("system_identifier") or "")
    if not re.fullmatch(r"[0-9]{6,20}", sysid):
        reasons.append("environment.json system_identifier missing")
    smoke_targets = [l.split() for l in smoke if l.startswith("TARGET ")]
    smoke_kv = dict(kv.split("=", 1) for kv in (smoke_targets[0][1:] if len(smoke_targets) == 1 else []) if "=" in kv)
    if len(smoke_targets) != 1 or smoke_kv.get("system_identifier") != sysid \
            or not re.fullmatch(r"tfai_test_[a-z0-9_]{1,40}", smoke_kv.get("database", "")):
        reasons.append("smoke log TARGET line missing or names another cluster or a non-test database")

    # ---- target
    for key in VERSION_KEYS:
        if not env.get(key):
            reasons.append(f"measured version missing: {key}")
    if env.get("server_version") and not str(env["server_version"]).startswith("PostgreSQL "):
        reasons.append("server_version is not a measured SELECT version() string")
    try:
        num = int(env.get("server_version_num", ""))
    except ValueError:
        num = None
    if num is None or not 170000 <= num < 180000:
        reasons.append(f"PostgreSQL major is not 17 (server_version_num {env.get('server_version_num')!r})")
    tgt = res.get("measured_target") or {}
    if tgt.get("server_version_num") != str(env.get("server_version_num")):
        reasons.append("runtime-connection server_version_num differs from the environment record")
    if tgt.get("server_version") != env.get("server_version"):
        reasons.append("runtime-connection version() differs from the environment record")
    if str(tgt.get("server_port")) != str(env.get("server_port")):
        reasons.append("runtime-connection port differs from the environment record (different target)")
    if tgt.get("role") != "tfai_app" or not re.fullmatch(r"tfai_test_[a-z0-9_]{1,40}", tgt.get("database") or ""):
        reasons.append("runtime measurement is not tfai_app on a tfai_test_* database")
    if tgt.get("error") or str(tgt.get("system_identifier")) != sysid:
        reasons.append("pytest target cluster system identifier differs from the environment record (different cluster)")

    # ---- completeness and outcomes
    collected = res.get("collected") or []
    results = res.get("results") or []
    scope = (res.get("invocation") or {}).get("scope")
    if scope != "FULL":
        reasons.append(f"execution scope {scope!r} is not FULL (targeted or partial selection)")
    inv_items = {i["nodeid"]: sorted(i.get("tids", [])) for i in inv.get("items", [])}
    if set(inv_items) != set(collected):
        diff = sorted(set(inv_items) ^ set(collected))
        reasons.append(f"collected node IDs differ from the independent inventory ({len(collected)} vs {len(inv_items)}"
                       f"{', e.g. ' + diff[0] if diff else ''})")
    if not collected:
        reasons.append("test_results.json records no collected tests")
    if len(set(collected)) != len(collected):
        reasons.append("duplicate collected node IDs")
    calls = [r for r in results if r.get("when", "call") == "call"]
    setup_skips = [r for r in results if r.get("when") == "setup" and r.get("outcome") == "skipped"]
    accounted = [r["nodeid"] for r in calls + setup_skips]
    if len(set(accounted)) != len(accounted):
        reasons.append("duplicate result records")
    missing = sorted(set(collected) - set(accounted))
    extra = sorted(set(accounted) - set(collected))
    if missing:
        reasons.append(f"{len(missing)} collected test(s) without a result (truncated or partial run), e.g. {missing[0]}")
    if extra:
        reasons.append(f"{len(extra)} result(s) for tests that were not collected, e.g. {extra[0]}")
    skipped_ok = set()
    for r in results:
        if r.get("nodeid") in inv_items and r.get("when", "call") in ("call", "setup") \
                and sorted(r.get("tids", [])) != inv_items[r["nodeid"]]:
            reasons.append(f"test-ID markers of {r['nodeid']} differ from the inventory")
    json_outcome = {r["nodeid"]: r.get("outcome") for r in calls + setup_skips}
    for r in results:
        out, when = r.get("outcome"), r.get("when", "call")
        if out == "passed":
            continue
        if out == "skipped" and r.get("env_optional"):
            skipped_ok.add(r["nodeid"])
            continue
        reasons.append(f"{when} {out}: {r.get('nodeid')}" + (" (skip without env_optional)" if out == "skipped" else ""))
    try:
        root = ET.parse(paths["junit"]).getroot()
        props = {p.get("name"): p.get("value") for p in root.iter("property")}
        if props.get("run_id") != run_id:
            reasons.append(f"junit.xml run_id {props.get('run_id')!r} != {run_id!r}")
        if props.get("commit") != commit:
            reasons.append(f"junit.xml commit {props.get('commit')!r} != tested commit (stale JUnit)")
        cases = list(root.iter("testcase"))
        ids = [junit_nodeid(c) for c in cases]
        if sorted(ids) != sorted(collected):
            diff = sorted(set(ids) ^ set(collected))
            reasons.append(f"junit.xml test cases do not match the collected node IDs ({len(ids)} vs "
                           f"{len(collected)}{', e.g. ' + diff[0] if diff else ''})")
        suites = [root] if root.tag == "testsuite" else list(root.iter("testsuite"))
        declared = {k: sum(int(su.get(k, 0)) for su in suites) for k in ("tests", "failures", "errors", "skipped")}
        actual_skips = sum(1 for c in cases if c.find("skipped") is not None)
        if declared["tests"] != len(cases) or declared["skipped"] != actual_skips or declared["failures"] \
                or declared["errors"]:
            reasons.append(f"junit.xml suite totals {declared} do not match its {len(cases)} cases / {actual_skips} skips")
        for c, nid in zip(cases, ids):
            if c.find("failure") is not None or c.find("error") is not None:
                reasons.append(f"junit.xml failure/error: {nid}")
            junit_out = "skipped" if c.find("skipped") is not None else "passed"
            if nid in json_outcome and json_outcome[nid] in ("passed", "skipped") and json_outcome[nid] != junit_out:
                reasons.append(f"per-case outcome differs: JUnit {junit_out} vs results {json_outcome[nid]}: {nid}")
            if junit_out == "skipped" and nid not in skipped_ok:
                reasons.append(f"junit.xml skip not declared env_optional: {nid}")
    except ET.ParseError:
        reasons.append("junit.xml unreadable")
    counts = _summary_counts(log)
    if counts is None:
        reasons.append("test_run.log has no pytest summary line")
    else:
        if set(counts) - {"passed", "skipped", "deselected", "warning"}:
            reasons.append(f"test_run.log summary reports {counts}")
        n_passed = sum(1 for r in calls if r.get("outcome") == "passed")
        if counts.get("passed", 0) != n_passed or counts.get("skipped", 0) != len(skipped_ok):
            reasons.append(f"test_run.log summary {counts} differs from results ({n_passed} passed, "
                           f"{len(skipped_ok)} skipped)")
        if counts.get("deselected"):
            reasons.append("test_run.log summary shows deselected tests (partial selection)")
    if env.get("pytest_exit") != 0 or res.get("exitstatus") != 0:
        reasons.append(f"pytest exit status {env.get('pytest_exit')}/{res.get('exitstatus')} is not 0")
    if env.get("smoke_exit") != 0:
        reasons.append(f"smoke exit status {env.get('smoke_exit')} is not 0")

    if reasons:
        raise RunInvalid(reasons)
    return {
        "run_id": run_id,
        "evidence_class": "BUILDER",
        "commit": commit,
        "clean_tree": True,
        "post_run_clean": True,
        "measured": {k: env[k] for k in VERSION_KEYS + ("server_version_num", "server_port") if k in env},
        "measured_target": tgt,
        "system_identifier": sysid,
        "scope": "FULL",
        "collected": len(collected),
        "tests_passed": sum(1 for r in calls if r.get("outcome") == "passed"),
        "env_optional_skipped": sorted(skipped_ok),
        "inputs": {INPUTS[k]: _sha256(p) for k, p in paths.items()},
    }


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
