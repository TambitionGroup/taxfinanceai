"""B-22 release record (T12-05): bound to the tested commit, the fixture hashes and the per-assertion results
of one builder evidence run. Exercised on a throwaway git repository holding a synthetic evidence run."""
import hashlib
import importlib.util
import json
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("release_record", ROOT / "ops" / "release_record.py")


def load():
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def git(repo, *args):
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True).stdout.strip()


def sha(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


@pytest.fixture
def repo(tmp_path):
    r = tmp_path / "repo"
    r.mkdir()
    git(r, "init", "-q")
    git(r, "config", "user.email", "builder@synthetic.invalid")
    git(r, "config", "user.name", "Synthetic Builder")
    for rel in load().FIXTURE_FILES:
        f = r / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f"synthetic fixture {rel}\n")
    (r / "worker" / "src").mkdir(parents=True)
    (r / "worker" / "src" / "app.js").write_text("// synthetic worker\n")
    (r / "worker" / "package.json").write_text('{"version": "0.1.0"}')
    (r / "app.py").write_text("print('synthetic')\n")
    git(r, "add", "-A")
    git(r, "commit", "-q", "-m", "code")
    tested = git(r, "rev-parse", "HEAD")
    run = r / "evidence" / "runs" / "20261127T000000Z-abc123"
    run.mkdir(parents=True)
    results = {"run": run.name, "commit": tested, "exitstatus": 0, "outbound_attempts": [], "results": [
        {"nodeid": "tests/test_x.py::test_a", "when": "call", "outcome": "passed", "tids": ["T01-01"]},
        {"nodeid": "tests/test_x.py::test_b", "when": "call", "outcome": "passed", "tids": ["T01-01", "T12-05"]}]}
    (run / "test_results.json").write_text(json.dumps(results))
    (run / "environment.json").write_text(json.dumps({"commit": tested, "server_version": "PostgreSQL 17.12",
                                                      "contract_digest": "c" * 64, "schema_head": 1}))
    (run / "TFAI_TEST_MVP_0.3_builder_derived.csv").write_text(
        "Test_ID,Priority,Execution_Status,Independent_Status\nT01-01,P0,PASS,NOT_EXECUTED\nT12-05,P2,PASS,NOT_EXECUTED\n")
    inputs = {n: sha(run / n) for n in ("test_results.json", "environment.json")}
    (run / "run_validation.json").write_text(json.dumps({
        "run_id": run.name, "evidence_class": "BUILDER", "commit": tested, "clean_tree": True, "post_run_clean": True,
        "scope": "FULL", "collected": 2, "tests_passed": 2, "env_optional_skipped": [], "inputs": inputs}))
    git(r, "add", "-A")
    git(r, "commit", "-q", "-m", "evidence")
    return {"root": r, "run": run, "tested": tested}


def build(repo):
    return load().build_record(repo["root"], repo["run"])


@pytest.mark.tid("T12-05")
def test_release_record_binds_commit_fixture_hashes_and_per_assertion_results(repo):
    rec = build(repo)
    assert rec["tested_commit"] == repo["tested"] and rec["head_commit"] == git(repo["root"], "rev-parse", "HEAD")
    assert rec["status"] == "BUILDER_RELEASE_CANDIDATE"  # never an acceptance
    assert rec["fixture_hashes"] == {rel: sha(repo["root"] / rel) for rel in load().FIXTURE_FILES}
    assert rec["evidence"]["files"]["test_results.json"] == sha(repo["run"] / "test_results.json")
    by_id = {a["test_id"]: a for a in rec["assertions"]}
    assert by_id["T01-01"]["builder_status"] == "PASS" and by_id["T01-01"]["independent_status"] == "NOT_EXECUTED"
    assert {c["nodeid"] for c in by_id["T01-01"]["cases"]} == {"tests/test_x.py::test_a", "tests/test_x.py::test_b"}
    assert all(c["outcome"] == "passed" for a in rec["assertions"] for c in a["cases"])
    # H-2 §9 H-07: the record names the database contract and the Worker release
    assert rec["contract"] == {"tool_catalogue_digest": "c" * 64, "schema_head": 1}
    assert rec["worker_release"]["version"] == "0.1.0" and len(rec["worker_release"]["src_sha256"]) == 64
    out = load().write_record(repo["root"], rec)
    assert json.loads(out.read_text())["tested_commit"] == repo["tested"] and out.with_suffix(".md").exists()


@pytest.mark.tid("T12-05")
@pytest.mark.parametrize("defect", ["failed_case", "tampered_input", "code_after_test", "dirty_tree", "not_full",
                                    "outbound"])
def test_release_record_is_refused_for_unusable_evidence(repo, defect):
    run, root = repo["run"], repo["root"]
    if defect == "failed_case":
        t = json.loads((run / "test_results.json").read_text())
        t["results"][0]["outcome"] = "failed"
        (run / "test_results.json").write_text(json.dumps(t))
        v = json.loads((run / "run_validation.json").read_text())
        v["inputs"]["test_results.json"] = sha(run / "test_results.json")
        (run / "run_validation.json").write_text(json.dumps(v))
        git(root, "commit", "-qam", "x")
    elif defect == "tampered_input":
        (run / "environment.json").write_text('{"commit": "other"}')
        git(root, "commit", "-qam", "x")
    elif defect == "code_after_test":
        (root / "app.py").write_text("print('changed after the tested commit')\n")
        git(root, "commit", "-qam", "x")
    elif defect == "dirty_tree":
        (root / "app.py").write_text("print('uncommitted')\n")
    elif defect == "not_full":
        v = json.loads((run / "run_validation.json").read_text())
        v["scope"] = "TARGETED"
        (run / "run_validation.json").write_text(json.dumps(v))
        git(root, "commit", "-qam", "x")
    elif defect == "outbound":
        t = json.loads((run / "test_results.json").read_text())
        t["outbound_attempts"] = [{"host": "203.0.113.7"}]
        (run / "test_results.json").write_text(json.dumps(t))
        v = json.loads((run / "run_validation.json").read_text())
        v["inputs"]["test_results.json"] = sha(run / "test_results.json")
        (run / "run_validation.json").write_text(json.dumps(v))
        git(root, "commit", "-qam", "x")
    mod = load()
    with pytest.raises(mod.ReleaseRefused):
        mod.build_record(root, run)
