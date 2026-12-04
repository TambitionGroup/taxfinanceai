#!/usr/bin/env python3
"""B-22 release record (T12-05): one builder evidence run, bound to the tested commit, the fixture hashes
and the per-assertion results. Refuses when the evidence cannot support a release candidate.

REV-014 R14-B02: the record trusts no summary of the run. It requires the complete prescribed evidence set,
re-validates the run (tools/validate_run.py: identity, collection, results, JUnit, log counts, exit statuses,
smoke log SMOKE_OK) and requires run_validation.json to equal that fresh validation; it re-derives the builder
status (tools/derive_test_status.py) and requires the run's derived TEST/RTM files to be byte-identical. Builder
status comes from that derivation, for the IDs this run executed only; independent status is never read from
builder evidence: it is NOT_EXECUTED unless a verified independent record exists, and none is part of a builder run.

Usage: ops/release_record.py evidence/runs/<run_id>
Writes release/<run_id>/TFAI_Release_Record.json and .md. The record is a BUILDER release candidate:
independent acceptance and the Owner's go-live decision stay outside it.
"""
import csv
import datetime
import hashlib
import io
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import derive_test_status  # noqa: E402
import validate_run  # noqa: E402

# Files whose content defines the synthetic fixtures and shipped templates the evidence was produced with.
FIXTURE_FILES = (
    "tests/fixtures.py",
    "tests/conftest.py",
    "tests/mcp.py",
    "tests/b19_world.py",
    "worker/test/fakes.mjs",
    "docs/TFAI_Synthetic_Fixtures_Sprint01.md",
    "ops/release_manifest.json",
    "requirements.lock",
    "worker/package-lock.json",
)
# Paths that may change between the tested commit and the head that holds its evidence and record.
EVIDENCE_PATHS = ("evidence/", "release/")
# The Owner's required-review list (configuration approved by SHA-256 at admission, not code) may be saved later
OWNER_CONFIG_FILES = ("governance/admission/REQUIRED_REVIEWS.json",)
# R14-B02: the prescribed evidence set of a builder run (ops/evidence_run.sh)
REQUIRED_EVIDENCE = tuple(validate_run.INPUTS.values()) + (
    "run_validation.json", "derived_status.json", derive_test_status.TEST_OUT, derive_test_status.RTM_OUT)
INDEPENDENT_STATUS_SOURCE = "none: independent results are not part of builder evidence (qa/sprint-NN records only)"


class ReleaseRefused(Exception):
    pass


def _git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True, text=True).stdout.strip()


def _git_paths(root, older, newer):
    """REV-031 R31-B01: every path added, deleted, modified or type-changed, losslessly (rename detection off,
    NUL-delimited, nothing stripped). Raises CalledProcessError on a failed diff."""
    raw = subprocess.run(["git", "-C", str(root), "-c", "core.quotePath=false", "diff", "--no-renames", "--no-ext-diff",
                          "--name-only", "-z", older, newer], check=True, capture_output=True).stdout
    return [p.decode("utf-8", "surrogateescape") for p in raw.split(b"\0") if p]


def _sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def _refuse(why):
    raise ReleaseRefused(why)


def _worker_release(root):
    """H-2 §9 H-07: the Worker release the record names (package version and a digest of its source)."""
    pkg, src = root / "worker" / "package.json", root / "worker" / "src"
    if not pkg.exists() or not src.is_dir():
        return None
    h = hashlib.sha256()
    for f in sorted(src.rglob("*.js")):
        h.update(f.relative_to(root).as_posix().encode() + b"\0" + f.read_bytes() + b"\0")
    return {"version": json.loads(pkg.read_text()).get("version"), "src_sha256": h.hexdigest()}


def build_record(root, run_dir):
    root, run = Path(root).resolve(), Path(run_dir).resolve()
    if _git(root, "status", "--porcelain"):
        _refuse("working tree is not clean")
    missing = [n for n in REQUIRED_EVIDENCE if not (run / n).is_file()]
    if missing:
        _refuse(f"prescribed evidence missing: {missing}")
    try:
        fresh = validate_run.validate(run)
    except validate_run.RunInvalid as e:
        _refuse(f"the run is not valid evidence: {e.reasons}")
    try:
        v = json.loads((run / "run_validation.json").read_text(encoding="utf-8"))
    except ValueError:
        _refuse("run_validation.json is unreadable")
    if v != fresh:
        _refuse("run_validation.json differs from a fresh validation of the run's evidence")
    t = json.loads((run / "test_results.json").read_text(encoding="utf-8"))
    if v.get("evidence_class") != "BUILDER" or v.get("scope") != "FULL":
        _refuse("evidence is not a FULL builder run")
    if not (v.get("clean_tree") and v.get("post_run_clean")):
        _refuse("evidence run was not on a clean tree")
    if v.get("env_optional_skipped"):
        _refuse(f"environment-optional tests were skipped: {v['env_optional_skipped']}")
    if v.get("collected") != v.get("tests_passed") or t.get("exitstatus") != 0:
        _refuse("not every collected test passed")
    if t.get("outbound_attempts"):
        _refuse("outbound network attempts were recorded")
    tested = v["commit"]
    if t.get("commit") != tested:
        _refuse("test results name another commit")
    head = _git(root, "rev-parse", "HEAD")
    try:
        _git(root, "merge-base", "--is-ancestor", tested, head)
    except subprocess.CalledProcessError:
        _refuse("the tested commit is not an ancestor of HEAD")
    try:
        changed = _git_paths(root, tested, head)
    except subprocess.CalledProcessError:
        _refuse("the paths changed after the tested commit cannot be listed")
    stray = [p for p in changed if not p.startswith(EVIDENCE_PATHS) and p not in OWNER_CONFIG_FILES]
    if stray:
        _refuse(f"code changed after the tested commit: {stray[:5]}")
    # the baseline and declarations at HEAD are those of the tested commit (no change outside evidence paths)
    try:
        files, report = derive_test_status.derive(run, fresh, root)
    except derive_test_status.DerivationRefused as e:
        _refuse(f"builder status cannot be derived from the run: {e}")
    for name, text in files.items():
        if (run / name).read_bytes() != text.encode("utf-8"):
            _refuse(f"{name} differs from the status derived from the run's evidence")
    try:
        if json.loads((run / "derived_status.json").read_text(encoding="utf-8")) != report:
            _refuse("derived_status.json differs from the status derived from the run's evidence")
    except ValueError:
        _refuse("derived_status.json is unreadable")
    executed = set(report["executed_ids"])
    cases = {}
    for r in t["results"]:
        if r.get("when") != "call":
            continue
        if r.get("outcome") != "passed":
            _refuse(f"{r['nodeid']} did not pass")
        for tid in r.get("tids", []):
            cases.setdefault(tid, []).append({"nodeid": r["nodeid"], "outcome": r["outcome"]})
    rows = {row["Test_ID"]: row for row in csv.DictReader(io.StringIO(files[derive_test_status.TEST_OUT]))}
    assertions = []
    for tid in sorted(set(rows) | set(cases)):
        row = rows.get(tid, {})
        builder = row.get("Execution_Status", "NOT_DERIVED") if tid in executed else "NOT_EXECUTED"
        assertions.append({"test_id": tid, "priority": row.get("Priority", ""),
                           "builder_status": builder, "independent_status": "NOT_EXECUTED",
                           "cases": sorted(cases.get(tid, []), key=lambda c: c["nodeid"])})
    counts = {}
    for a in assertions:
        counts[a["builder_status"]] = counts.get(a["builder_status"], 0) + 1
    env = json.loads((run / "environment.json").read_text())
    return {
        "record": "TFAI release record (B-22, T12-05)",
        "status": "BUILDER_RELEASE_CANDIDATE",
        "release_id": run.name,
        "tested_commit": tested,
        "head_commit": head,
        "created_at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "environment": {k: env.get(k) for k in ("server_version", "python", "django", "psycopg") if k in env},
        "evidence": {"run_id": run.name, "path": str(run.relative_to(root)),
                     "files": {p.name: _sha(p) for p in sorted(run.iterdir()) if p.is_file()}},
        "fixture_hashes": {rel: _sha(root / rel) for rel in FIXTURE_FILES if (root / rel).exists()},
        "contract": {"tool_catalogue_digest": env.get("contract_digest"), "schema_head": env.get("schema_head")},
        "worker_release": _worker_release(root),
        "client_note": "a release that changes the tool-catalogue digest needs a new Claude conversation (H-07)",
        "status_counts": counts,
        "builder_status_source": "derived from this run's evidence (tools/derive_test_status.py); IDs the run did "
                                 "not execute are NOT_EXECUTED",
        "independent_status_source": INDEPENDENT_STATUS_SOURCE,
        "assertions": assertions,
        "not_included": ["independent acceptance (ChatGPT review records)", "Owner go-live decision", "deployment"],
    }


def write_record(root, rec):
    out_dir = Path(root) / "release" / rec["release_id"]
    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / "TFAI_Release_Record.json"
    out.write_text(json.dumps(rec, indent=1, sort_keys=True) + "\n")
    lines = [f"# TFAI release record {rec['release_id']}", "",
             f"- Status: **{rec['status']}** (builder evidence; not accepted)",
             f"- Tested commit: `{rec['tested_commit']}`; head: `{rec['head_commit']}`",
             f"- Evidence: `{rec['evidence']['path']}`",
             f"- Database contract: tool-catalogue digest `{rec['contract']['tool_catalogue_digest']}`, "
             f"schema head `{rec['contract']['schema_head']}`; Worker release: `{json.dumps(rec['worker_release'])}`",
             f"- {rec['client_note']}",
             f"- Assertion status counts: {json.dumps(rec['status_counts'], sort_keys=True)}", "",
             "| Fixture file | SHA-256 |", "|---|---|"]
    lines += [f"| `{k}` | `{v}` |" for k, v in rec["fixture_hashes"].items()]
    lines += ["", "| Test ID | Priority | Builder | Independent | Cases |", "|---|---|---|---|---|"]
    lines += [f"| {a['test_id']} | {a['priority']} | {a['builder_status']} | {a['independent_status']} | {len(a['cases'])} |"
              for a in rec["assertions"]]
    out.with_suffix(".md").write_text("\n".join(lines) + "\n")
    return out


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = Path(__file__).resolve().parent.parent
    try:
        rec = build_record(root, argv[1])
    except ReleaseRefused as e:
        print(f"RELEASE_REFUSED: {e}", file=sys.stderr)
        return 2
    print(f"RELEASE_RECORD {write_record(root, rec)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
