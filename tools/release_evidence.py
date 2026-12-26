#!/usr/bin/env python3
"""Evidence records and release-record checks (FSD 1.0 FU-14 §17; OPS-002, OPS-004, OPS-007, OPS-008, OPS-012).

Evidence record (schema ``tfai-evidence-record/1``, ``governance/schemas/TFAI_Evidence_Record.schema.json``): one JSON
file per test or drill execution, written beside its raw output and never overwritten, so a FAIL stays on record and
its re-run names it in ``retest_of``. A result without a record is not counted.

Release record (schema ``tfai-release-record/1``, template ``governance/templates/TFAI_Release_Record_Template.json``):

* ``evidence_index`` lists every evidence record of the release, failed runs included; it must equal the records in
  ``evidence_dir`` and may only grow between versions of the release record (a failed run is never removed);
* the six release steps (build, tests, migration, QA deployment, backup check, restore drill) and the eight test sets
  are derived from the records at the release commit: a record at another commit is rejected as stale, a step or set
  without a record is NOT_EXECUTED, and only PASS counts as passed (BLOCKED and NOT_EXECUTED never do);
* the PRE_DEPLOYMENT check needs every step and test set PASS at the release commit, the RTM diff link, a PASS
  ID-consistency record (REL-005) and the ``hosting`` values of the installation (NFR-015: database region, Worker
  deployment, Google Drive location, RPO and RTO targets, as the runbook states them); while it fails, only the
  deployment is blocked: the other checks still run;
* the timeline holds the five Owner-visible steps (PR, builder evidence, independent review, Owner authorization,
  Owner acceptance), each once, with its link and the release commit, in that order; DEPLOYED only after the
  authorization and a passed PRE_DEPLOYMENT check; authorization and acceptance only from the Owner.

Builder records are never independent: the independent-review step needs an executor role INDEPENDENT.

CLI::

  tools/release_evidence.py record --out-dir DIR --step TESTS --req OPS-002 --wp WP-00 --env LOCAL_CLUSTER \\
      --command "..." --expected "..." --actual "..." --status PASS --output DIR/test_run.log
  tools/release_evidence.py record-run RUN_ID --repo OWNER/NAME --out-dir DIR --step TESTS --req OPS-002 --wp WP-00
  tools/release_evidence.py check-release release/R1a/TFAI_Release_Record.json [--previous OLD.json]

``record-run`` (TFAI-DEC-DEVOPS-006) makes the record of a test run on GitHub: it saves the log of the test job beside
the record and takes commit, status and counts from GitHub, not from the caller. Only a night run or a run by hand is
taken: a pull request run tests the merge with the target branch, not the commit itself.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import re
import secrets
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EVIDENCE_SCHEMA = "tfai-evidence-record/1"
RELEASE_SCHEMA = "tfai-release-record/1"
STATUSES = ("PASS", "FAIL", "BLOCKED", "NOT_EXECUTED")
REASON_REQUIRED = ("BLOCKED", "NOT_EXECUTED")
OUTPUT_REQUIRED = ("PASS", "FAIL")
EXECUTOR_ROLES = ("BUILDER", "INDEPENDENT")
ENVIRONMENTS = ("LOCAL_CLUSTER", "GITHUB_RUNNER", "QA_NEON", "QA_WORKER", "REVIEW_ENVIRONMENT", "PRODUCTION")
# OPS-002: each of these leaves an evidence file naming the exact commit
STEPS = ("BUILD", "TESTS", "MIGRATION", "QA_DEPLOYMENT", "BACKUP_CHECK", "RESTORE_DRILL", "ID_CONSISTENCY")
RELEASE_STEPS = ("BUILD", "TESTS", "MIGRATION", "QA_DEPLOYMENT", "BACKUP_CHECK", "RESTORE_DRILL")
# OPS-012 / FU-14: the test scope of every release
TEST_SETS = ("API_MCP", "PWA", "SECURITY", "FINANCIAL_INTEGRITY", "UPGRADE_MIGRATION", "BACKUP_RESTORE",
             "INTERRUPTION_RECOVERY", "ROLLBACK")
# OPS-004: the five steps of a release, in order
FIVE_STEPS = ("PR", "BUILDER_EVIDENCE", "INDEPENDENT_REVIEW", "OWNER_AUTHORIZATION", "OWNER_ACCEPTANCE")
TIMELINE_KINDS = FIVE_STEPS + ("PRE_DEPLOYMENT_PASSED", "DEPLOYED")
OWNER_ONLY = ("OWNER_AUTHORIZATION", "OWNER_ACCEPTANCE")
ACTOR_ROLES = ("OWNER", "BUILDER", "INDEPENDENT")
# NFR-015: where the installation runs and what it promises, stated in plain terms in every release record
HOSTING_KEYS = ("database_region", "worker_deployment", "drive_location", "rpo_target", "rto_target")
PLACEHOLDER = re.compile(r"^(?:|tbd|todo|n/?a|unknown|replace.*|<.*>)$", re.IGNORECASE)
SHA = re.compile(r"^[0-9a-f]{40}$")
REQ_ID = re.compile(r"^[A-Z]{2,5}-[0-9]{3}(\.[A-Z])?$")  # SET-001.D, SET-012.D exist in the register
WORK_PACKET = re.compile(r"^WP-[0-9]{2}[a-z]?$")
RECORD_ID = re.compile(r"^EV-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}$")
LINK = re.compile(r"^https://\S+$")
RUN_URL = re.compile(r"^https://github\.com/[\w.-]+/[\w.-]+/actions/runs/[0-9]+$", re.A)
RUN_COUNTS = re.compile(r"\b[0-9]+ (?:passed|failed|skipped|errors?)\b.* in [0-9.]+s(?: \([0-9:]+\))?")  # pytest's last line
TIMESTAMP = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
REQUIRED = ("schema", "record_id", "created_at", "commit", "requirement_ids", "work_packet", "executor",
            "environment", "command", "expected", "actual", "status", "reason", "output", "issue_links",
            "retest_of", "step", "test_set")


class EvidenceError(ValueError):
    pass


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def _now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# ------------------------------------------------------------------------------------------------ evidence records
def validate_record(rec: dict) -> list[str]:
    """Violations of one evidence record (empty when valid)."""
    errs = []
    missing = [k for k in REQUIRED if k not in rec]
    if missing:
        return [f"missing field(s): {', '.join(missing)}"]
    extra = sorted(set(rec) - set(REQUIRED))
    if extra:
        errs.append(f"unknown field(s): {', '.join(extra)}")
    if rec["schema"] != EVIDENCE_SCHEMA:
        errs.append(f"schema must be {EVIDENCE_SCHEMA}")
    if not isinstance(rec["record_id"], str) or not RECORD_ID.match(rec["record_id"]):
        errs.append("record_id must look like EV-YYYYMMDDTHHMMSSZ-xxxxxx")
    if not isinstance(rec["created_at"], str) or not TIMESTAMP.match(rec["created_at"]):
        errs.append("created_at must be a UTC timestamp YYYY-MM-DDTHH:MM:SSZ")
    if not isinstance(rec["commit"], str) or not SHA.match(rec["commit"]):
        errs.append("commit must be a full 40-character commit SHA")
    reqs = rec["requirement_ids"]
    if not isinstance(reqs, list) or not reqs or not all(isinstance(r, str) and REQ_ID.match(r) for r in reqs):
        errs.append("requirement_ids must be a non-empty list of register IDs such as OPS-002")
    if not isinstance(rec["work_packet"], str) or not WORK_PACKET.match(rec["work_packet"]):
        errs.append("work_packet must look like WP-00 or WP-09a")
    ex = rec["executor"]
    if not isinstance(ex, dict) or set(ex) != {"role", "name"} or ex.get("role") not in EXECUTOR_ROLES \
            or not isinstance(ex.get("name"), str) or not ex["name"].strip():
        errs.append(f"executor must be {{role: {'|'.join(EXECUTOR_ROLES)}, name}}")
    env = rec["environment"]
    if not isinstance(env, dict) or set(env) != {"kind", "versions"} or env.get("kind") not in ENVIRONMENTS \
            or not isinstance(env.get("versions"), dict) \
            or not all(isinstance(k, str) and isinstance(v, str) for k, v in env.get("versions", {}).items()):
        errs.append(f"environment must be {{kind: {'|'.join(ENVIRONMENTS)}, versions: {{name: version}}}}")
    elif env["kind"] == "GITHUB_RUNNER" and not RUN_URL.match(env["versions"].get("run_url", "")):
        errs.append("a GITHUB_RUNNER record must give its run in environment.versions.run_url")
    for k in ("command", "expected", "actual"):
        if not isinstance(rec[k], str) or not rec[k].strip():
            errs.append(f"{k} must be a non-empty text")
    status = rec["status"]
    if status not in STATUSES:
        errs.append(f"status must be one of {', '.join(STATUSES)}")
    reason = rec["reason"]
    if status in REASON_REQUIRED and not (isinstance(reason, str) and reason.strip()):
        errs.append(f"a {status} record must give its reason")
    if reason is not None and not isinstance(reason, str):
        errs.append("reason must be a text or null")
    out = rec["output"]
    if out is not None and (not isinstance(out, dict) or set(out) != {"path", "sha256"}
                            or not isinstance(out.get("path"), str) or out["path"].startswith("/") or ".." in Path(out["path"]).parts
                            or not isinstance(out.get("sha256"), str) or not re.fullmatch(r"[0-9a-f]{64}", out["sha256"])):
        errs.append("output must be {path (relative to the repository root), sha256} or null")
    if status in OUTPUT_REQUIRED and out is None:
        errs.append(f"a {status} record must name its raw output")
    links = rec["issue_links"]
    if not isinstance(links, list) or not all(isinstance(u, str) and LINK.match(u) for u in links):
        errs.append("issue_links must be a list of https links")
    if rec["retest_of"] is not None and not (isinstance(rec["retest_of"], str) and RECORD_ID.match(rec["retest_of"])):
        errs.append("retest_of must be the record_id of the failed run or null")
    if rec["step"] is None and rec["test_set"] is None:
        errs.append("a record names its release step, its test set or both")
    if rec["step"] is not None and rec["step"] not in STEPS:
        errs.append(f"step must be one of {', '.join(STEPS)}")
    if rec["test_set"] is not None and rec["test_set"] not in TEST_SETS:
        errs.append(f"test_set must be one of {', '.join(TEST_SETS)}")
    return errs


def load_records(directory: Path) -> dict[str, dict]:
    """Every evidence record in ``directory`` (``EV-*.json``), validated; a file name must equal its record_id."""
    recs = {}
    for f in sorted(Path(directory).glob("EV-*.json")):
        rec = json.loads(f.read_text(encoding="utf-8"))
        errs = validate_record(rec)
        if errs:
            raise EvidenceError(f"{f.name}: " + "; ".join(errs))
        if f.stem != rec["record_id"]:
            raise EvidenceError(f"{f.name}: file name differs from record_id {rec['record_id']}")
        recs[rec["record_id"]] = rec
    return recs


def write_record(out_dir: Path, *, root: Path = ROOT, commit: str | None = None, now: str | None = None,
                 **fields) -> Path:
    """Write one evidence record beside its raw output and return its path. The output's SHA-256 is taken from the
    file; the record is created exclusively and never overwritten; a ``retest_of`` must name a FAIL record in the
    same directory."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    commit = commit or subprocess.run(["git", "-C", str(root), "rev-parse", "HEAD"], check=True,
                                      capture_output=True, text=True).stdout.strip()
    created = now or _now()
    rid = f"EV-{created.replace('-', '').replace(':', '')[:16]}-{secrets.token_hex(3)}"
    output = fields.pop("output", None)
    out = None
    if output is not None:
        p = Path(output)
        full = p if p.is_absolute() else root / p
        if not full.is_file():
            raise EvidenceError(f"output {output} does not exist")
        try:
            rel_path = full.resolve().relative_to(Path(root).resolve()).as_posix()
        except ValueError:
            raise EvidenceError(f"output {output} is outside the repository") from None
        out = {"path": rel_path, "sha256": _sha256(full)}
    rec = {"schema": EVIDENCE_SCHEMA, "record_id": rid, "created_at": created, "commit": commit,
           "requirement_ids": fields.pop("requirement_ids"), "work_packet": fields.pop("work_packet"),
           "executor": fields.pop("executor"), "environment": fields.pop("environment"),
           "command": fields.pop("command"), "expected": fields.pop("expected"), "actual": fields.pop("actual"),
           "status": fields.pop("status"), "reason": fields.pop("reason", None), "output": out,
           "issue_links": fields.pop("issue_links", []), "retest_of": fields.pop("retest_of", None),
           "step": fields.pop("step", None), "test_set": fields.pop("test_set", None)}
    if fields:
        raise EvidenceError(f"unknown field(s): {', '.join(sorted(fields))}")
    errs = validate_record(rec)
    if errs:
        raise EvidenceError("; ".join(errs))
    if rec["retest_of"] is not None:
        prev = out_dir / f"{rec['retest_of']}.json"
        if not prev.is_file() or json.loads(prev.read_text(encoding="utf-8"))["status"] != "FAIL":
            raise EvidenceError(f"retest_of {rec['retest_of']} is not a FAIL record in {out_dir}")
    path = out_dir / f"{rid}.json"
    with path.open("x", encoding="utf-8") as f:  # never overwrite: a failed run stays on record
        json.dump(rec, f, indent=1, sort_keys=True)
        f.write("\n")
    return path


def _github(path: str) -> bytes:
    r = subprocess.run(["gh", "api", path], capture_output=True)
    if r.returncode != 0:
        raise EvidenceError(f"GitHub did not answer {path}: {r.stderr.decode('utf-8', 'replace').strip()[-300:]}")
    return r.stdout


def record_run(run_id: int, repo: str, out_dir: Path, *, root: Path = ROOT, versions: dict | None = None,
               **fields) -> Path:
    """Write the evidence record of a finished ``ci.yml`` run on GitHub, with the job's log as its raw output."""
    base = f"repos/{repo}/actions"
    run = json.loads(_github(f"{base}/runs/{run_id}"))
    if run["path"].split("@")[0] != ".github/workflows/ci.yml" or run["event"] not in ("schedule", "workflow_dispatch"):
        raise EvidenceError(f"run {run_id} is no night run and no run by hand of ci.yml, so it did not test the commit itself")
    jobs = [j for j in json.loads(_github(f"{base}/runs/{run_id}/jobs"))["jobs"] if j["name"] in ("full", "named")]
    if len(jobs) != 1 or jobs[0]["conclusion"] not in ("success", "failure", "timed_out"):
        raise EvidenceError(f"run {run_id} has no finished test job")
    job = jobs[0]
    if job["name"] != "full" and fields.get("step") == "TESTS":
        raise EvidenceError(f"run {run_id} ran only the tests named by hand; the step TESTS needs a full run")
    data = _github(f"{base}/jobs/{job['id']}/logs")
    counts = RUN_COUNTS.findall(data.decode("utf-8", "replace"))
    if job["conclusion"] == "success" and not counts:
        raise EvidenceError(f"the log of run {run_id} holds no test counts")
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    log = out_dir / f"github_run_{run_id}_{run['run_attempt']}.log"
    if log.exists() and log.read_bytes() != data:
        raise EvidenceError(f"{log} exists with another content")
    log.write_bytes(data)
    if not counts:
        status, reason, actual = "BLOCKED", "the job ended before the tests", f"job {job['conclusion']}, no test counts"
    else:
        status, reason, actual = "PASS" if job["conclusion"] == "success" else "FAIL", None, counts[-1]
    what = "the full suite" if job["name"] == "full" else run["display_title"]
    return write_record(out_dir, root=root, commit=run["head_sha"], output=log.resolve(), status=status, reason=reason,
                        actual=actual, expected="every test passes",
                        command=f"ci.yml, {run['event']}, attempt {run['run_attempt']}: {what}",
                        environment={"kind": "GITHUB_RUNNER", "versions": {
                            **(versions or {}), "run_url": f"https://github.com/{repo}/actions/runs/{run_id}"}}, **fields)


def derive(records: dict[str, dict], commit: str, root: Path = ROOT) -> dict:
    """Status of every release step and test set at ``commit`` from the records. A record at another commit is
    stale and rejected; a record whose output changed since it was written is rejected; the latest valid record of
    a step or set decides its status; none gives NOT_EXECUTED. Failed runs and their re-runs are listed."""
    rejected, by_key = [], {}
    for rid, rec in sorted(records.items(), key=lambda kv: (kv[1]["created_at"], kv[0])):
        if rec["commit"] != commit:
            rejected.append(f"{rid}: stale: its commit {rec['commit']} differs from the release commit {commit}")
            continue
        out = rec["output"]
        if out is not None:
            f = Path(root) / out["path"]
            if f.is_file() and _sha256(f) != out["sha256"]:
                rejected.append(f"{rid}: its output {out['path']} changed after the record was written")
                continue
            if not f.is_file():
                rejected.append(f"{rid}: its output {out['path']} is missing")
                continue
        for key in (("step", rec["step"]), ("test_set", rec["test_set"])):
            if key[1] is not None:
                by_key.setdefault(key, []).append(rec)
    retests = {rec["retest_of"]: rid for rid, rec in records.items() if rec["retest_of"]}

    def status_of(kind, name):
        recs = by_key.get((kind, name), [])
        if not recs:
            return {"status": "NOT_EXECUTED", "reason": "no evidence record at the release commit", "records": [],
                    "executed_by": [], "failed_runs": []}
        last = recs[-1]
        return {"status": last["status"], "reason": last["reason"], "records": [r["record_id"] for r in recs],
                "executed_by": sorted({f"{r['executor']['role']}: {r['executor']['name']}" for r in recs}),
                "failed_runs": [{"record": r["record_id"], "resolved_by": retests.get(r["record_id"])}
                                for r in recs if r["status"] == "FAIL"]}
    return {"steps": {s: status_of("step", s) for s in STEPS},
            "test_sets": {t: status_of("test_set", t) for t in TEST_SETS},
            "rejected": rejected}


# ------------------------------------------------------------------------------------------------ release records
def _index(records: dict[str, dict]) -> list[dict]:
    return [{"record": rid, "status": rec["status"], "commit": rec["commit"]} for rid, rec in sorted(records.items())]


def check_pre_deployment(rel: dict, derived: dict) -> list[str]:
    """OPS-007: what the PRE_DEPLOYMENT stage still lacks (empty when it passes)."""
    gaps = []
    if not isinstance(rel.get("release_commit"), str) or not SHA.match(rel.get("release_commit") or ""):
        gaps.append("release_commit is missing")
    if not isinstance(rel.get("rtm_diff_link"), str) or not LINK.match(rel.get("rtm_diff_link") or ""):
        gaps.append("rtm_diff_link is missing")
    hosting = rel.get("hosting") if isinstance(rel.get("hosting"), dict) else {}
    for k in HOSTING_KEYS:
        v = hosting.get(k)
        if not isinstance(v, str) or PLACEHOLDER.match(v.strip()):
            gaps.append(f"hosting.{k} is missing (NFR-015)")
    for s in RELEASE_STEPS + ("ID_CONSISTENCY",):
        st = derived["steps"][s]
        if st["status"] != "PASS":
            gaps.append(f"step {s} is {st['status']}" + (f" ({st['reason']})" if st["reason"] else ""))
    for t in TEST_SETS:
        st = derived["test_sets"][t]
        if st["status"] != "PASS":
            gaps.append(f"test set {t} is {st['status']}" + (f" ({st['reason']})" if st["reason"] else ""))
    return gaps


def check_timeline(rel: dict, pre_deployment_passed: bool, final: bool = False) -> list[str]:
    """OPS-004 five-step check and OPS-007 entry rules. While the release is in progress a later step may still be
    missing; a step recorded without every earlier step is always a violation. ``final`` (the accepted release)
    requires all five."""
    errs = []
    commit = rel.get("release_commit")
    seen = {}
    for i, e in enumerate(rel.get("timeline") or []):
        kind = e.get("kind")
        if kind not in TIMELINE_KINDS:
            errs.append(f"timeline[{i}]: unknown kind {kind!r}")
            continue
        if kind in seen and kind != "DEPLOYED":
            errs.append(f"{kind} appears more than once (one per release)")
            continue
        for k in ("at", "by", "role", "link", "commit"):
            if not e.get(k):
                errs.append(f"{kind}: {k} is missing")
        if e.get("at") and not TIMESTAMP.match(e["at"]):
            errs.append(f"{kind}: at must be a UTC timestamp")
        if e.get("link") and not LINK.match(e["link"]):
            errs.append(f"{kind}: link must be an https link")
        if e.get("commit") and e["commit"] != commit:
            errs.append(f"{kind}: commit {e['commit']} differs from the release commit {commit} (stale)")
        if e.get("role") not in ACTOR_ROLES:
            errs.append(f"{kind}: role must be one of {', '.join(ACTOR_ROLES)}")
        if kind in OWNER_ONLY and e.get("role") != "OWNER":
            errs.append(f"{kind} is refused: it is not from the Owner")
        if kind == "INDEPENDENT_REVIEW" and e.get("role") != "INDEPENDENT":
            errs.append("INDEPENDENT_REVIEW is refused: builder evidence is never independent")
        seen.setdefault(kind, e)
    for i, k in enumerate(FIVE_STEPS):
        if k in seen:
            errs += [f"{k} is recorded without the earlier step {j}" for j in FIVE_STEPS[:i] if j not in seen]
        elif final:
            errs.append(f"{k} is missing")
    present = [k for k in FIVE_STEPS if k in seen and seen[k].get("at")]
    for a, b in zip(present, present[1:]):
        if seen[b]["at"] < seen[a]["at"]:
            errs.append(f"{b} is recorded before {a}")
    auth = seen.get("OWNER_AUTHORIZATION")
    pre = seen.get("PRE_DEPLOYMENT_PASSED")
    if auth and (not pre or (pre.get("at") and auth.get("at") and auth["at"] < pre["at"])):
        errs.append("OWNER_AUTHORIZATION is recorded before the PRE_DEPLOYMENT check passed")
    if pre and not pre_deployment_passed:
        errs.append("PRE_DEPLOYMENT_PASSED is recorded but the PRE_DEPLOYMENT check fails")
    for i, e in enumerate(rel.get("timeline") or []):
        if e.get("kind") != "DEPLOYED":
            continue
        if not pre_deployment_passed:
            errs.append("DEPLOYED is refused: the PRE_DEPLOYMENT check does not pass")
        if not auth or (e.get("at") and auth.get("at") and e["at"] < auth["at"]):
            errs.append("DEPLOYED is recorded before the Owner authorization")
    return errs


def check_release(rel: dict, root: Path = ROOT, previous: dict | None = None, final: bool = False) -> dict:
    """Check one release record. Returns ``{"violations", "pre_deployment", "deployment_allowed", "derived"}``.
    A PRE_DEPLOYMENT gap blocks only the deployment; it is not a violation of the record. ``final`` checks the
    accepted release: all five steps must be present."""
    violations = []
    if rel.get("schema") != RELEASE_SCHEMA:
        violations.append(f"schema must be {RELEASE_SCHEMA}")
    commit = rel.get("release_commit") or ""
    ev_dir = Path(root) / (rel.get("evidence_dir") or "")
    records = load_records(ev_dir) if rel.get("evidence_dir") and ev_dir.is_dir() else {}
    derived = derive(records, commit, root) if SHA.match(commit) else derive({}, commit, root)
    violations += [f"evidence {r}" for r in derived["rejected"] if "stale" not in r]
    if (rel.get("evidence_index") or []) != _index(records):
        violations.append("evidence_index differs from the records in evidence_dir (every run is listed, failed runs too)")
    if previous is not None:
        kept = {e["record"] for e in rel.get("evidence_index") or []}
        for e in previous.get("evidence_index") or []:
            if e["record"] not in kept:
                violations.append(f"evidence record {e['record']} ({e['status']}) was removed from the release record")
    claimed = rel.get("claimed_status") or {}
    for name, st in claimed.items():
        actual = (derived["steps"].get(name) or derived["test_sets"].get(name) or {}).get("status")
        if actual is None:
            violations.append(f"claimed_status names unknown step or test set {name}")
        elif st != actual:
            violations.append(f"{name} is recorded {st} but its evidence at the release commit is {actual}")
    gaps = check_pre_deployment(rel, derived)
    violations += check_timeline(rel, not gaps, final)
    authorized = any(e.get("kind") == "OWNER_AUTHORIZATION" and e.get("role") == "OWNER"
                     for e in rel.get("timeline") or [])
    return {"violations": violations, "pre_deployment": gaps,
            "deployment_allowed": not gaps and not violations and authorized, "derived": derived}


def summary_lines(result: dict) -> list[str]:
    """Plain status lines for the release record and a status view: BLOCKED and NOT_EXECUTED stay as they are, with
    their reason; only PASS is ever shown as passed."""
    lines = []
    for group in ("steps", "test_sets"):
        for name, st in result["derived"][group].items():
            text = f"{name}: {st['status']}"
            if st["status"] != "PASS" and st["reason"]:
                text += f" ({st['reason']})"
            lines.append(text)
    passed = sum(1 for g in ("steps", "test_sets") for st in result["derived"][g].values() if st["status"] == "PASS")
    total = len(STEPS) + len(TEST_SETS)
    lines.append(f"passed {passed} of {total}; deployment {'allowed' if result['deployment_allowed'] else 'blocked'}")
    return lines


# ------------------------------------------------------------------------------------------------------------- CLI
def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("record", help="write one evidence record")
    g = sub.add_parser("record-run", help="write the evidence record of a test run on GitHub")
    g.add_argument("run_id", type=int)
    g.add_argument("--repo", required=True, metavar="OWNER/NAME")
    for p in (w, g):
        p.add_argument("--out-dir", required=True)
        p.add_argument("--req", action="append", required=True, dest="requirement_ids")
        p.add_argument("--wp", required=True, dest="work_packet")
        p.add_argument("--executor-role", default="BUILDER", choices=EXECUTOR_ROLES)
        p.add_argument("--executor-name", default="Claude (builder)")
        p.add_argument("--version", action="append", default=[], help="name=version")
        p.add_argument("--issue", action="append", default=[], dest="issue_links")
        p.add_argument("--retest-of")
        p.add_argument("--step", choices=STEPS)
        p.add_argument("--test-set", choices=TEST_SETS)
    w.add_argument("--commit")
    w.add_argument("--env", required=True, choices=ENVIRONMENTS)
    w.add_argument("--command", required=True)
    w.add_argument("--expected", required=True)
    w.add_argument("--actual", required=True)
    w.add_argument("--status", required=True, choices=STATUSES)
    w.add_argument("--reason")
    w.add_argument("--output")
    c = sub.add_parser("check-release", help="check a release record")
    c.add_argument("record")
    c.add_argument("--previous")
    c.add_argument("--final", action="store_true", help="the accepted release: all five steps required")
    a = ap.parse_args(argv)
    try:
        if a.cmd in ("record", "record-run"):
            fields = {"requirement_ids": a.requirement_ids, "work_packet": a.work_packet, "issue_links": a.issue_links,
                      "executor": {"role": a.executor_role, "name": a.executor_name}, "retest_of": a.retest_of,
                      "step": a.step, "test_set": a.test_set}
            versions = dict(v.split("=", 1) for v in a.version)
            if a.cmd == "record-run":
                p = record_run(a.run_id, a.repo, Path(a.out_dir), versions=versions, **fields)
            else:
                p = write_record(Path(a.out_dir), commit=a.commit, environment={"kind": a.env, "versions": versions},
                                 command=a.command, expected=a.expected, actual=a.actual, status=a.status,
                                 reason=a.reason, output=a.output, **fields)
            print(p)
            return 0
        rel = json.loads(Path(a.record).read_text(encoding="utf-8"))
        prev = json.loads(Path(a.previous).read_text(encoding="utf-8")) if a.previous else None
        res = check_release(rel, ROOT, prev, a.final)
        for line in summary_lines(res):
            print(line)
        for g in res["pre_deployment"]:
            print(f"PRE_DEPLOYMENT gap: {g}")
        for v in res["violations"]:
            print(f"VIOLATION: {v}")
        return 1 if res["violations"] else 0
    except (EvidenceError, FileExistsError) as e:
        print(f"refused: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
