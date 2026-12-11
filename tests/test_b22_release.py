"""B-22 release record (T12-05): bound to the tested commit, the fixture hashes and the per-assertion results
of one builder evidence run. Exercised on a throwaway git repository holding a synthetic evidence run."""
import hashlib
import importlib.util
import json
import subprocess
import sys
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


RUN_ID = "20261127T000000Z-abc123"
SYSID = "7700000000000000002"
SERVER = "PostgreSQL 17.12 on x86_64-pc-linux-gnu"
CASES = [("tests/test_x.py::test_a", ["T01-01"]), ("tests/test_x.py::test_b", ["T01-01", "T12-05"])]
TEST_FIELDS = ["Test_ID", "Priority", "Phase", "Execution_Status", "Actual_Result", "Evidence_Commit",
               "Independent_Status"]


def write_tools_and_baseline(r):
    """The evidence tools of this repository and a synthetic TEST/RTM 0.3 baseline with coverage declarations.
    T99-01 carries a historical PASS but is not executed by the run."""
    for rel in ("tools/validate_run.py", "tools/derive_test_status.py"):
        (r / rel).parent.mkdir(parents=True, exist_ok=True)
        (r / rel).write_bytes((ROOT / rel).read_bytes())
    (r / "docs").mkdir(exist_ok=True)
    (r / "docs" / "TFAI_TEST_MVP_0.3_Candidate.csv").write_text(
        ",".join(TEST_FIELDS) + "\n"
        "T01-01,P0,ALPHA,NOT_EXECUTED,,,NOT_EXECUTED\n"
        "T12-05,P2,ALPHA,NOT_EXECUTED,,,NOT_EXECUTED\n"
        "T99-01,P1,ALPHA,PASS,PASS: historical,0000000000000000000000000000000000000000,NOT_EXECUTED\n")
    (r / "docs" / "TFAI_RTM_MVP_0.3_Candidate.csv").write_text(
        "Requirement_ID,Test_Assertion_Refs,Execution_Status\nM-01,T01-01;T12-05,NOT_EXECUTED\n")
    (r / "tests" / "coverage_declarations.csv").write_text(
        "Test_ID,Coverage,Expected_Cases,Executed_Subpredicates,Deferred_Subpredicates\n"
        "T01-01,FULL,tests/test_x.py::test_a;tests/test_x.py::test_b,synthetic,\n"
        "T12-05,FULL,tests/test_x.py::test_b,synthetic,\n")


def write_run(run, commit):
    """A complete synthetic builder run of ``commit`` (every prescribed evidence file, mutually consistent)."""
    run.mkdir(parents=True)
    nodes = [n for n, _ in CASES]
    (run / "environment.json").write_text(json.dumps({
        "run_id": RUN_ID, "commit": commit, "clean_tree": True, "post_run_clean": True, "post_run_commit": commit,
        "evidence_class": "BUILDER", "server_version": SERVER, "server_version_num": "170012", "server_port": "5547",
        "system_identifier": SYSID, "python": "3.12.3", "django": "5.2.19", "psycopg": "3.3.9", "pytest_exit": 0,
        "smoke_exit": 0, "contract_digest": "c" * 64, "schema_head": 1}))
    target = {"server_version": SERVER, "server_version_num": "170012", "server_port": "5547",
              "database": "tfai_test_main", "role": "tfai_app", "system_identifier": SYSID}
    (run / "test_results.json").write_text(json.dumps({
        "run": RUN_ID, "commit": commit, "exitstatus": 0, "invocation": {"scope": "FULL", "args": ["-v"]},
        "collected": nodes, "measured_target": target, "outbound_attempts": [],
        "results": [{"nodeid": n, "when": "call", "outcome": "passed", "tids": t} for n, t in CASES]}))
    (run / "collected_inventory.json").write_text(json.dumps({"run": RUN_ID, "commit": commit, "items": [
        {"nodeid": n, "tids": t, "env_optional": []} for n, t in CASES]}))
    xml = "".join(f'<testcase classname="tests.test_x" name="{n.split("::")[1]}"/>' for n in nodes)
    (run / "junit.xml").write_text(
        f'<testsuites><testsuite name="pytest" tests="{len(nodes)}" failures="0" errors="0" skipped="0">'
        f'<properties><property name="run_id" value="{RUN_ID}"/><property name="commit" value="{commit}"/>'
        f'</properties>{xml}</testsuite></testsuites>')
    (run / "test_run.log").write_text(f"platform linux\nTFAI_RUN_ID={RUN_ID} COMMIT={commit}\ncollected 2 items\n"
                                      "============================= 2 passed in 1.23s =============================\n")
    (run / "fresh_install_smoke.log").write_text(f"RUN_ID={RUN_ID}\nCOMMIT={commit}\n== steps\n"
                                                 f"TARGET database=tfai_test_smoke system_identifier={SYSID}\nSMOKE_OK\n")


def tool(r, script, run):
    res = subprocess.run([sys.executable, "-I", "-B", f"tools/{script}", str(run)], cwd=r, capture_output=True, text=True)
    assert res.returncode == 0, res.stdout + res.stderr
    return res.stdout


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
    write_tools_and_baseline(r)
    git(r, "add", "-A")
    git(r, "commit", "-q", "-m", "code")
    tested = git(r, "rev-parse", "HEAD")
    run = r / "evidence" / "runs" / RUN_ID
    write_run(run, tested)
    tool(r, "validate_run.py", run)  # writes run_validation.json, as ops/evidence_run.sh does
    (run / "derived_status.json").write_text(tool(r, "derive_test_status.py", run))
    git(r, "add", "-A")
    git(r, "commit", "-q", "-m", "evidence")
    return {"root": r, "run": run, "tested": tested}


def rehash(run, name):
    """Re-record one input's hash in run_validation.json (a consistent-looking edit of the evidence)."""
    v = json.loads((run / "run_validation.json").read_text())
    v["inputs"][name] = sha(run / name)
    (run / "run_validation.json").write_text(json.dumps(v, indent=1) + "\n")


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
    # REV-014 R14-B02: builder status only from this run's evidence; an ID it did not execute is NOT_EXECUTED,
    # whatever the baseline carries; independent status is never taken from builder input
    assert by_id["T99-01"]["builder_status"] == "NOT_EXECUTED" and rec["status_counts"] == {"PASS": 2, "NOT_EXECUTED": 1}
    assert all(a["independent_status"] == "NOT_EXECUTED" for a in rec["assertions"])
    assert set(rec["evidence"]["files"]) >= {"environment.json", "test_results.json", "junit.xml", "test_run.log",
                                              "fresh_install_smoke.log", "collected_inventory.json", "run_validation.json",
                                              "TFAI_TEST_MVP_0.3_builder_derived.csv", "TFAI_RTM_MVP_0.3_builder_derived.csv"}
    assert {c["nodeid"] for c in by_id["T01-01"]["cases"]} == {"tests/test_x.py::test_a", "tests/test_x.py::test_b"}
    assert all(c["outcome"] == "passed" for a in rec["assertions"] for c in a["cases"])
    # H-2 §9 H-07: the record names the database contract and the Worker release
    assert rec["contract"] == {"tool_catalogue_digest": "c" * 64, "schema_head": 1}
    assert rec["worker_release"]["version"] == "0.1.0" and len(rec["worker_release"]["src_sha256"]) == 64
    out = load().write_record(repo["root"], rec)
    assert json.loads(out.read_text())["tested_commit"] == repo["tested"] and out.with_suffix(".md").exists()


@pytest.mark.tid("T12-05")
@pytest.mark.parametrize("defect", ["failed_case", "tampered_input", "code_after_test", "dirty_tree", "not_full",
                                    "outbound", "missing_input", "unlisted_missing_input", "altered_derived_status",
                                    "injected_independent_status", "inconsistent_count", "failed_smoke",
                                    "missing_smoke", "missing_derived"])
def test_release_record_is_refused_for_unusable_evidence(repo, defect):
    run, root = repo["run"], repo["root"]
    derived = run / "TFAI_TEST_MVP_0.3_builder_derived.csv"
    if defect == "failed_case":
        t = json.loads((run / "test_results.json").read_text())
        t["results"][0]["outcome"] = "failed"
        (run / "test_results.json").write_text(json.dumps(t))
        rehash(run, "test_results.json")
    elif defect == "tampered_input":
        (run / "environment.json").write_text('{"commit": "other"}')
    elif defect == "code_after_test":
        (root / "app.py").write_text("print('changed after the tested commit')\n")
    elif defect == "dirty_tree":
        (root / "app.py").write_text("print('uncommitted')\n")
    elif defect == "not_full":
        v = json.loads((run / "run_validation.json").read_text())
        v["scope"] = "TARGETED"
        (run / "run_validation.json").write_text(json.dumps(v))
    elif defect == "outbound":
        t = json.loads((run / "test_results.json").read_text())
        t["outbound_attempts"] = [{"host": "203.0.113.7"}]
        (run / "test_results.json").write_text(json.dumps(t))
        rehash(run, "test_results.json")
    elif defect == "missing_input":  # a prescribed input removed, its hash still listed
        (run / "junit.xml").unlink()
    elif defect == "unlisted_missing_input":  # a prescribed input removed together with its listed hash
        (run / "junit.xml").unlink()
        v = json.loads((run / "run_validation.json").read_text())
        del v["inputs"]["junit.xml"]
        (run / "run_validation.json").write_text(json.dumps(v, indent=1) + "\n")
    elif defect == "altered_derived_status":  # an evidence-only edit of the derived builder status
        t = derived.read_text()
        assert "T01-01,P0,ALPHA,PASS" in t
        derived.write_text(t.replace("T01-01,P0,ALPHA,PASS", "T01-01,P0,ALPHA,PARTIAL", 1))
    elif defect == "injected_independent_status":  # builder input claiming an independent result
        lines = derived.read_text().splitlines(keepends=True)
        lines[1] = lines[1].rstrip("\n").rsplit(",", 1)[0] + ",PASS\n"
        derived.write_text("".join(lines))
    elif defect == "inconsistent_count":  # the log summary no longer matches the results
        log = run / "test_run.log"
        log.write_text(log.read_text().replace(" 2 passed in ", " 3 passed in "))
        rehash(run, "test_run.log")
    elif defect == "failed_smoke":
        smoke = run / "fresh_install_smoke.log"
        smoke.write_text(smoke.read_text().replace("SMOKE_OK\n", "FAIL: no company redirect\n"))
        rehash(run, "fresh_install_smoke.log")
    elif defect == "missing_smoke":
        (run / "fresh_install_smoke.log").unlink()
        v = json.loads((run / "run_validation.json").read_text())
        del v["inputs"]["fresh_install_smoke.log"]
        (run / "run_validation.json").write_text(json.dumps(v, indent=1) + "\n")
    elif defect == "missing_derived":
        derived.unlink()
    if defect != "dirty_tree":
        git(root, "add", "-A")
        git(root, "commit", "-qm", "x")
    mod = load()
    with pytest.raises(mod.ReleaseRefused):
        mod.build_record(root, run)


@pytest.mark.tid("T12-05")
def test_the_owner_review_list_may_change_after_the_tested_commit(repo):
    """The required-review list is the Owner's configuration (approved by SHA-256 at admission), not code: saving it
    after the tested commit does not refuse the record; another file outside the evidence paths still does."""
    root, run = repo["root"], repo["run"]
    lst = root / "governance" / "admission" / "REQUIRED_REVIEWS.json"
    lst.parent.mkdir(parents=True)
    lst.write_text('{"records": []}\n')
    git(root, "add", "-A")
    git(root, "commit", "-qm", "the Owner's review list")
    assert load().build_record(root, run)["tested_commit"] == repo["tested"]
    (lst.parent / "OTHER.json").write_text("{}\n")
    git(root, "add", "-A")
    git(root, "commit", "-qm", "another governance file")
    mod = load()
    with pytest.raises(mod.ReleaseRefused, match="code changed after the tested commit"):
        mod.build_record(root, run)


@pytest.mark.tid("T12-05")
def test_a_path_renamed_onto_the_list_or_named_like_it_still_refuses_the_record(repo, monkeypatch):
    """REV-031 R31-B01: a tracked file moved onto the absent list path is a rename whose old path still counts; a path
    that differs from the list only by leading whitespace is another path; a failed diff refuses."""
    root, run = repo["root"], repo["run"]
    target = root / "governance" / "admission" / "REQUIRED_REVIEWS.json"
    target.parent.mkdir(parents=True)
    git(root, "mv", "app.py", "governance/admission/REQUIRED_REVIEWS.json")
    git(root, "commit", "-qm", "code moved onto the list path")
    mod = load()
    with pytest.raises(mod.ReleaseRefused, match=r"code changed after the tested commit: \['app.py'\]"):
        mod.build_record(root, run)
    git(root, "mv", "governance/admission/REQUIRED_REVIEWS.json", "app.py")
    target.write_text('{"records": []}\n')
    git(root, "add", "-A")
    git(root, "commit", "-qm", "the list, then a modification")
    target.write_text('{"records": [1]}\n')
    git(root, "commit", "-qam", "list modified")
    assert mod.build_record(root, run)["tested_commit"] == repo["tested"]  # control
    (target.parent.parent.parent / " governance").mkdir()
    (root / " governance" / "admission").mkdir()
    (root / " governance" / "admission" / "REQUIRED_REVIEWS.json").write_text("{}\n")
    git(root, "add", "-A")
    git(root, "commit", "-qm", "a whitespace-bearing sibling")
    with pytest.raises(mod.ReleaseRefused, match="code changed after the tested commit"):
        mod.build_record(root, run)


@pytest.mark.tid("T12-05")
def test_a_failed_diff_refuses_the_record(repo, monkeypatch):
    mod = load()
    real = mod._git

    def failing(root, *args):
        if args and args[0] == "diff":
            raise subprocess.CalledProcessError(128, ["git", *args])
        return real(root, *args)
    monkeypatch.setattr(mod, "_git", failing)
    monkeypatch.setattr(mod, "_git_paths", lambda root, *a: failing(root, "diff"), raising=False)
    with pytest.raises(mod.ReleaseRefused):
        mod.build_record(repo["root"], repo["run"])
