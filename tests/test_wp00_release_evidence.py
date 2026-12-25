"""WP-00 evidence records and release-record checks (FSD 1.0 FU-14 §17; OPS-002, OPS-004, OPS-007, OPS-008,
OPS-012). Synthetic commits and outputs only; no database."""
import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import release_evidence as rev  # noqa: E402

C = "c" * 40  # synthetic release commit
OLD = "0" * 40  # synthetic earlier commit
BUILDER = {"role": "BUILDER", "name": "Claude (builder)"}
LOCAL = {"kind": "LOCAL_CLUSTER", "versions": {"postgresql": "17.12", "python": "3.12.3"}}
EV_DIR = "release/R1a/evidence"
# NFR-015 (WP-01): the installation values a release record carries; synthetic here
HOSTING = {k: f"synthetic {k}" for k in rev.HOSTING_KEYS}


def record(root, *, commit=C, status="PASS", step=None, test_set=None, reason=None, retest_of=None, now=None,
           out_text="synthetic output\n"):
    out = root / EV_DIR / f"out-{step or test_set}-{status}-{commit[:4]}-{now or 'x'}.log"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(out_text)
    return rev.write_record(root / EV_DIR, root=root, commit=commit, now=now, requirement_ids=["OPS-002"],
                            work_packet="WP-00", executor=BUILDER, environment=LOCAL, command="ops/run_tests.sh",
                            expected="every case passes", actual=f"synthetic {status}", status=status, reason=reason,
                            output=None if status in ("BLOCKED", "NOT_EXECUTED") else out, retest_of=retest_of,
                            step=step, test_set=test_set)


def full_evidence(root):
    for s in rev.RELEASE_STEPS + ("ID_CONSISTENCY",):
        record(root, step=s, now="2027-01-10T10:00:00Z")
    for t in rev.TEST_SETS:
        record(root, test_set=t, now="2027-01-10T10:00:00Z")


def entry(kind, at, role="BUILDER", commit=C, link=None):
    return {"kind": kind, "at": at, "by": {"OWNER": "Owner", "INDEPENDENT": "Independent reviewer"}.get(role, "Claude"),
            "role": role, "link": link if link is not None else f"https://example.invalid/{kind.lower()}",
            "commit": commit}


def release(root, timeline=(), **over):
    recs = rev.load_records(root / EV_DIR) if (root / EV_DIR).is_dir() else {}
    rel = {"schema": rev.RELEASE_SCHEMA, "release": "R1a", "release_commit": C,
           "rtm_diff_link": "https://example.invalid/rtm-diff", "hosting": HOSTING, "evidence_dir": EV_DIR,
           "evidence_index": rev._index(recs), "claimed_status": {}, "timeline": list(timeline)}
    rel.update(over)
    return rel


FULL_TIMELINE = [entry("PR", "2027-01-10T09:00:00Z"),
                 entry("BUILDER_EVIDENCE", "2027-01-10T11:00:00Z"),
                 entry("PRE_DEPLOYMENT_PASSED", "2027-01-10T11:05:00Z"),
                 entry("INDEPENDENT_REVIEW", "2027-01-11T09:00:00Z", "INDEPENDENT"),
                 entry("OWNER_AUTHORIZATION", "2027-01-12T09:00:00Z", "OWNER"),
                 entry("DEPLOYED", "2027-01-12T10:00:00Z"),
                 entry("OWNER_ACCEPTANCE", "2027-01-13T09:00:00Z", "OWNER")]


@pytest.mark.req("OPS-002", "OPS-012")
def test_a_record_names_the_exact_commit_and_is_never_overwritten(tmp_path, monkeypatch):
    p = record(tmp_path, step="TESTS", now="2027-01-10T10:00:00Z")
    rec = json.loads(p.read_text())
    assert rev.validate_record(rec) == []
    assert rec["commit"] == C and rec["status"] == "PASS" and rec["executor"] == BUILDER
    assert rec["output"]["sha256"] == rev._sha256(tmp_path / rec["output"]["path"])
    assert p.name == rec["record_id"] + ".json"
    monkeypatch.setattr(rev.secrets, "token_hex", lambda n: rec["record_id"][-6:])
    with pytest.raises(FileExistsError):  # the same record id again: the first record stays as written
        record(tmp_path, step="TESTS", status="FAIL", now="2027-01-10T10:00:00Z")
    assert json.loads(p.read_text()) == rec


@pytest.mark.req("OPS-002", "OPS-008")
@pytest.mark.parametrize("change, message", [
    ({"commit": "abc1234"}, "40-character commit SHA"),
    ({"status": "BLOCKED", "reason": None, "output": None}, "BLOCKED record must give its reason"),
    ({"status": "NOT_EXECUTED", "reason": " ", "output": None}, "NOT_EXECUTED record must give its reason"),
    ({"output": None}, "PASS record must name its raw output"),
    ({"executor": {"role": "BUILDER", "name": ""}}, "executor must be"),
    ({"executor": {"role": "OWNER", "name": "x"}}, "executor must be"),
    ({"requirement_ids": ["ops-2"]}, "requirement_ids"),
    ({"requirement_ids": []}, "requirement_ids"),
    ({"step": None, "test_set": None}, "names its release step"),
    ({"step": "DEPLOY_PRODUCTION"}, "step must be one of"),
    ({"status": "PASSED"}, "status must be one of"),
    ({"output": {"path": "../outside.log", "sha256": "0" * 64}}, "relative to the repository root"),
    ({"surprise": 1}, "unknown field"),
])
def test_an_invalid_record_is_refused(tmp_path, change, message):
    rec = json.loads(record(tmp_path, step="BUILD").read_text())
    rec.update(change)
    assert any(message in e for e in rev.validate_record(rec)), rev.validate_record(rec)


@pytest.mark.req("OPS-012")
def test_a_retest_must_name_a_failed_run_and_an_output_must_exist(tmp_path):
    ok = record(tmp_path, step="BUILD")
    with pytest.raises(rev.EvidenceError, match="is not a FAIL record"):
        record(tmp_path, step="BUILD", retest_of=json.loads(ok.read_text())["record_id"])
    with pytest.raises(rev.EvidenceError, match="does not exist"):
        rev.write_record(tmp_path / EV_DIR, root=tmp_path, commit=C, requirement_ids=["OPS-002"], work_packet="WP-00",
                         executor=BUILDER, environment=LOCAL, command="x", expected="x", actual="x", status="PASS",
                         output=tmp_path / "missing.log", step="BUILD")
    outside = tmp_path / "outside.log"
    outside.write_text("synthetic\n")
    with pytest.raises(rev.EvidenceError, match="outside the repository"):
        rev.write_record(tmp_path / EV_DIR, root=tmp_path / EV_DIR, commit=C, requirement_ids=["OPS-002"],
                         work_packet="WP-00", executor=BUILDER, environment=LOCAL, command="x", expected="x",
                         actual="x", status="PASS", output=outside, step="BUILD")


@pytest.mark.req("OPS-002")
def test_a_stale_or_changed_record_is_rejected_and_a_step_without_a_record_is_not_executed(tmp_path):
    record(tmp_path, step="BUILD", now="2027-01-10T10:00:00Z")
    stale = json.loads(record(tmp_path, step="TESTS", commit=OLD, now="2027-01-10T10:01:00Z").read_text())
    changed = json.loads(record(tmp_path, step="MIGRATION", now="2027-01-10T10:02:00Z").read_text())
    (tmp_path / changed["output"]["path"]).write_text("edited after the record was written\n")
    d = rev.derive(rev.load_records(tmp_path / EV_DIR), C, tmp_path)
    assert d["steps"]["BUILD"]["status"] == "PASS"
    assert d["steps"]["TESTS"]["status"] == "NOT_EXECUTED"  # its only record is at another commit
    assert d["steps"]["MIGRATION"]["status"] == "NOT_EXECUTED"
    assert d["steps"]["QA_DEPLOYMENT"] == {"status": "NOT_EXECUTED", "reason": "no evidence record at the release commit",
                                           "records": [], "executed_by": [], "failed_runs": []}
    assert any(r.startswith(stale["record_id"]) and "stale" in r and OLD in r for r in d["rejected"])
    assert any(r.startswith(changed["record_id"]) and "changed after the record was written" in r for r in d["rejected"])
    res = rev.check_release(release(tmp_path), tmp_path)
    assert any("changed after" in v for v in res["violations"])
    assert "step TESTS is NOT_EXECUTED (no evidence record at the release commit)" in res["pre_deployment"]


@pytest.mark.req("OPS-012")
def test_a_failed_run_stays_on_record_with_its_resolution(tmp_path):
    full_evidence(tmp_path)
    fail = json.loads(record(tmp_path, test_set="SECURITY", status="FAIL", now="2027-01-10T10:10:00Z").read_text())
    retest = json.loads(record(tmp_path, test_set="SECURITY", retest_of=fail["record_id"],
                               now="2027-01-10T10:20:00Z").read_text())
    rel = release(tmp_path)
    res = rev.check_release(rel, tmp_path)
    sec = res["derived"]["test_sets"]["SECURITY"]
    assert sec["status"] == "PASS" and fail["record_id"] in sec["records"] and retest["record_id"] in sec["records"]
    assert sec["failed_runs"] == [{"record": fail["record_id"], "resolved_by": retest["record_id"]}]
    assert sec["executed_by"] == ["BUILDER: Claude (builder)"]
    assert res["violations"] == []
    dropped = dict(rel, evidence_index=[e for e in rel["evidence_index"] if e["record"] != fail["record_id"]])
    assert "evidence_index differs" in " ".join(rev.check_release(dropped, tmp_path)["violations"])
    (tmp_path / EV_DIR / f"{fail['record_id']}.json").unlink()  # removing the file as well
    shrunk = release(tmp_path)
    assert any(f"evidence record {fail['record_id']} (FAIL) was removed" in v
               for v in rev.check_release(shrunk, tmp_path, previous=rel)["violations"])


@pytest.mark.req("OPS-008", "OPS-012")
def test_blocked_is_never_reported_as_passed_and_blocks_only_its_own_set(tmp_path):
    full_evidence(tmp_path)
    record(tmp_path, test_set="PWA", status="BLOCKED", reason="synthetic connector unavailable",
           now="2027-01-10T10:30:00Z")
    rel = release(tmp_path)
    res = rev.check_release(rel, tmp_path)
    assert res["derived"]["test_sets"]["PWA"]["status"] == "BLOCKED"
    assert all(st["status"] == "PASS" for name, st in res["derived"]["test_sets"].items() if name != "PWA")
    lines = rev.summary_lines(res)
    assert "PWA: BLOCKED (synthetic connector unavailable)" in lines
    total = len(rev.STEPS) + len(rev.TEST_SETS)
    assert lines[-1] == f"passed {total - 1} of {total}; deployment blocked"
    assert res["pre_deployment"] == ["test set PWA is BLOCKED (synthetic connector unavailable)"]
    assert res["violations"] == []  # only the deployment is blocked
    claimed = dict(rel, claimed_status={"PWA": "PASS"})
    assert "PWA is recorded PASS but its evidence at the release commit is BLOCKED" in \
        rev.check_release(claimed, tmp_path)["violations"]


@pytest.mark.req("OPS-007")
def test_a_pre_deployment_gap_blocks_only_the_deployment(tmp_path):
    full_evidence(tmp_path)
    in_progress = FULL_TIMELINE[:2]
    res = rev.check_release(release(tmp_path, in_progress, rtm_diff_link=None), tmp_path)
    assert res["pre_deployment"] == ["rtm_diff_link is missing"]
    assert res["violations"] == [] and res["deployment_allowed"] is False
    early = rev.check_release(release(tmp_path, FULL_TIMELINE[:3], rtm_diff_link=None), tmp_path)
    assert "PRE_DEPLOYMENT_PASSED is recorded but the PRE_DEPLOYMENT check fails" in early["violations"]
    ready = rev.check_release(release(tmp_path, FULL_TIMELINE[:5]), tmp_path)
    assert ready["pre_deployment"] == [] and ready["violations"] == [] and ready["deployment_allowed"] is True
    final = rev.check_release(release(tmp_path, FULL_TIMELINE), tmp_path, final=True)
    assert final["violations"] == []


def _without(kind):
    return [e for e in FULL_TIMELINE if e["kind"] != kind]


def _replace(kind, **over):
    return [dict(e, **over) if e["kind"] == kind else e for e in FULL_TIMELINE]


@pytest.mark.req("OPS-004", "OPS-007")
@pytest.mark.parametrize("timeline, message", [
    (_without("PR"), "PR is missing"),
    (_without("BUILDER_EVIDENCE"), "BUILDER_EVIDENCE is missing"),
    (_without("INDEPENDENT_REVIEW"), "INDEPENDENT_REVIEW is missing"),
    (_without("OWNER_AUTHORIZATION"), "OWNER_AUTHORIZATION is missing"),
    (_without("OWNER_ACCEPTANCE"), "OWNER_ACCEPTANCE is missing"),
    (_replace("INDEPENDENT_REVIEW", link=""), "INDEPENDENT_REVIEW: link is missing"),
    (_replace("PR", commit=OLD), "PR: commit " + OLD + " differs from the release commit"),
    (_replace("OWNER_ACCEPTANCE", at="2027-01-11T12:00:00Z"), "OWNER_ACCEPTANCE is recorded before OWNER_AUTHORIZATION"),
    (_replace("OWNER_ACCEPTANCE", role="BUILDER"), "OWNER_ACCEPTANCE is refused: it is not from the Owner"),
    (_replace("OWNER_AUTHORIZATION", role="INDEPENDENT"), "OWNER_AUTHORIZATION is refused: it is not from the Owner"),
    (_replace("INDEPENDENT_REVIEW", role="BUILDER"), "builder evidence is never independent"),
    (FULL_TIMELINE + [entry("OWNER_ACCEPTANCE", "2027-01-14T09:00:00Z", "OWNER")], "OWNER_ACCEPTANCE appears more than once"),
    (_replace("DEPLOYED", at="2027-01-11T10:00:00Z"), "DEPLOYED is recorded before the Owner authorization"),
    (_replace("PRE_DEPLOYMENT_PASSED", at="2027-01-12T12:00:00Z"),
     "OWNER_AUTHORIZATION is recorded before the PRE_DEPLOYMENT check passed"),
])
def test_the_five_step_check_refuses_an_incomplete_or_disordered_record(tmp_path, timeline, message):
    full_evidence(tmp_path)
    res = rev.check_release(release(tmp_path, timeline), tmp_path, final=True)
    assert any(message in v for v in res["violations"]), res["violations"]


@pytest.mark.req("OPS-004")
def test_a_later_step_without_its_predecessor_fails_even_in_progress(tmp_path):
    full_evidence(tmp_path)
    tl = [e for e in FULL_TIMELINE[:5] if e["kind"] != "INDEPENDENT_REVIEW"]
    res = rev.check_release(release(tmp_path, tl), tmp_path)
    assert "OWNER_AUTHORIZATION is recorded without the earlier step INDEPENDENT_REVIEW" in res["violations"]
    assert res["deployment_allowed"] is False


@pytest.mark.req("OPS-002", "OPS-004", "OPS-007")
def test_the_schema_and_template_match_the_checker():
    schema = json.loads((ROOT / "governance/schemas/TFAI_Evidence_Record.schema.json").read_text())
    assert schema["required"] == list(rev.REQUIRED) and set(schema["properties"]) == set(rev.REQUIRED)
    assert schema["properties"]["status"]["enum"] == list(rev.STATUSES)
    assert schema["properties"]["step"]["enum"] == list(rev.STEPS) + [None]
    assert schema["properties"]["test_set"]["enum"] == list(rev.TEST_SETS) + [None]
    assert schema["properties"]["executor"]["properties"]["role"]["enum"] == list(rev.EXECUTOR_ROLES)
    assert schema["properties"]["environment"]["properties"]["kind"]["enum"] == list(rev.ENVIRONMENTS)
    tmpl_path = ROOT / "governance/templates/TFAI_Release_Record_Template.json"
    tmpl = json.loads(tmpl_path.read_text())
    assert tmpl["schema"] == rev.RELEASE_SCHEMA and tmpl["release"] == "R1a" and tmpl["timeline"] == []
    res = rev.check_release(tmpl, ROOT)
    assert res["violations"] == [] and res["deployment_allowed"] is False
    assert {"release_commit is missing", "rtm_diff_link is missing"} <= set(res["pre_deployment"])
    out = subprocess.run([sys.executable, str(ROOT / "tools/release_evidence.py"), "check-release", str(tmpl_path)],
                         capture_output=True, text=True)
    assert out.returncode == 0, out.stderr
    total = len(rev.STEPS) + len(rev.TEST_SETS)
    assert f"passed 0 of {total}; deployment blocked" in out.stdout and "PASS" not in out.stdout.replace("PASSED", "")


def github(monkeypatch, *, event="workflow_dispatch", job="full", conclusion="success",
           log="2014 passed, 5 skipped in 3788.84s (1:03:08)"):
    run = {"path": ".github/workflows/ci.yml", "event": event, "run_attempt": 1, "head_sha": C,
           "display_title": "tests by name tests/test_x.py"}
    answers = {"runs/7": json.dumps(run), "jobs/8/logs": f"2027-01-10T10:00:00Z start\n2027-01-10T11:00:00Z {log}\n",
               "runs/7/jobs": json.dumps({"jobs": [{"id": 9, "name": "nightly", "conclusion": "skipped"},
                                                   {"id": 8, "name": job, "conclusion": conclusion}]})}
    monkeypatch.setattr(rev, "_github", lambda path: answers[path.removeprefix("repos/o/r/actions/")].encode())


def from_run(root, **over):
    return json.loads(rev.record_run(7, "o/r", root / EV_DIR, root=root, **{
        "requirement_ids": ["OPS-002"], "work_packet": "WP-00", "executor": BUILDER, "step": "TESTS", **over}).read_text())


@pytest.mark.req("OPS-002")
@pytest.mark.parametrize("conclusion, log, status, actual", [
    ("success", "2014 passed, 5 skipped in 3788.84s (1:03:08)", "PASS", "2014 passed, 5 skipped in 3788.84s (1:03:08)"),
    ("failure", "1 failed, 2013 passed in 3700.10s (1:01:40)", "FAIL", "1 failed, 2013 passed in 3700.10s (1:01:40)"),
    ("failure", "no registry served the PostgreSQL image", "BLOCKED", "job failure, no test counts"),
])
def test_a_run_on_github_gives_its_own_record(tmp_path, monkeypatch, conclusion, log, status, actual):
    """TFAI-DEC-DEVOPS-006: commit, status and counts come from GitHub; the job's log is the raw output."""
    github(monkeypatch, conclusion=conclusion, log=log)
    rec = from_run(tmp_path)
    assert (rec["status"], rec["actual"], rec["commit"]) == (status, actual, C)
    assert rec["environment"] == {"kind": "GITHUB_RUNNER", "versions": {"run_url": "https://github.com/o/r/actions/runs/7"}}
    assert log in (tmp_path / rec["output"]["path"]).read_text() and rev.validate_record(rec) == []
    assert rev.derive({rec["record_id"]: rec}, C, tmp_path)["steps"]["TESTS"]["status"] == status
    rec["environment"]["versions"] = {}
    assert "run_url" in "; ".join(rev.validate_record(rec))


@pytest.mark.req("OPS-002")
@pytest.mark.parametrize("answer, message", [
    ({"event": "pull_request"}, "did not test the commit itself"),
    ({"conclusion": "cancelled"}, "no finished test job"),
    ({"job": "quick"}, "no finished test job"),
    ({"job": "named"}, "needs a full run"),
    ({"log": "nothing"}, "no test counts"),
])
def test_a_run_that_is_no_evidence_is_refused(tmp_path, monkeypatch, answer, message):
    github(monkeypatch, **answer)
    with pytest.raises(rev.EvidenceError, match=message):
        from_run(tmp_path)
    assert not (tmp_path / EV_DIR).exists()
