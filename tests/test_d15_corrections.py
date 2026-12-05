"""D-15 corrections: TFAI-MVP-REV-CHATGPT-014 R14-B01 (a manual response is bound only by the initiating user on the
initiating connection of a live run), TFAI-MVP-REV-CHATGPT-016 R16-B01 (the release gate covers the fallback MATCH
evidence it relies on), and the admission listing of the D-15 records, which were reviewed after REV-029 (the
required-review list is in record-comment chronology, not record-number order). R14-B02 regressions are the T12-05
cases in tests/test_b22_release.py. Synthetic data only."""
import datetime
import json
import subprocess

import psycopg
import pytest
from django.conf import settings

from operations import admission

from . import test_h2_i5_admission as i5
from .conftest import TEST_DRIVE_ACCOUNT, TEST_PROJECTS, app_dsn, super_sql
from .mcp import call, connect, cred_of, ok
from .test_b10_skills import now_db, set_clock, start, task
from .test_b19_release import quarantine, release
from .test_b23_manual_provider import mx, real_clock, response_source, run_state, users  # noqa: F401 (fixtures)

FINDINGS = ["R14-B01", "R16-B01", "D15-LIST", "OWNER-LIST", "R31-B01", "R31-N01"]
TRACE = {}


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


# ---------------------------------------------------------------- R14-B01
def unbound(run, source):
    """No response evidence association, no RUN_MANUAL_RESPONSE audit and no draft for ``run`` and ``source``."""
    return (run_state(run)[2] is None
            and super_sql("SELECT count(*) FROM tfai_task_run WHERE response_source_id = %s", [source])[0][0] == 0
            and super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'RUN_MANUAL_RESPONSE' "
                          "AND detail->>'source_id' = %s", [source])[0][0] == 0
            and super_sql("SELECT count(*) FROM tfai_proposal WHERE origin_run_id = %s", [run])[0][0] == 0)


def manual(mx, who, started, source):
    """``who`` is a user key (its cached connection) or a cred dict (another connection)."""
    caller = who if isinstance(who, dict) else mx["u"][who]
    return call(caller, "task_run_result_manual", company_id=mx["A"], run_id=started["run_id"], epoch=started["epoch"],
                source_id=source)


def expire():
    set_clock(now_db() + datetime.timedelta(minutes=30, seconds=1))


@finding("R14-B01")
def test_r14_b01_another_member_recovering_an_expired_run_leaves_the_response_unbound(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)  # the initiator's eligible upload
    expire()
    res = manual(mx, "CPA-A", s, src)  # a member who is not the initiator
    assert (res["ok"], res["run_status"], res["reason"]) == (True, "ABANDONED", "LEASE_EXPIRED"), res
    assert run_state(s["run_id"])[0] == "ABANDONED" and unbound(s["run_id"], src)


@finding("R14-B01")
def test_r14_b01_the_initiator_on_another_connection_never_binds_the_response(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)
    other = connect(mx["u"]["USER-A"])  # the initiating user, another connection
    assert manual(mx, other, s, src)["code"] == "E-RUN-STALE"  # live run: refused, nothing changes
    assert run_state(s["run_id"])[0] == "RUNNING" and unbound(s["run_id"], src)
    expire()
    res = manual(mx, other, s, src)  # expired run: recovered, the response stays unbound
    assert (res["run_status"], res["reason"]) == ("ABANDONED", "LEASE_EXPIRED"), res
    assert unbound(s["run_id"], src)


@finding("R14-B01")
def test_r14_b01_the_initiator_after_expiry_does_not_bind_either(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)
    expire()
    res = manual(mx, "USER-A", s, src)
    assert (res["run_status"], res["reason"]) == ("ABANDONED", "LEASE_EXPIRED"), res
    assert unbound(s["run_id"], src)


@finding("R14-B01")
def test_r14_b01_an_inactive_initiator_makes_the_run_stale_without_binding_the_response(mx):
    s = start(mx, task(mx, who="USER-X"), who="USER-X", provider="MANUAL")
    src = response_source(mx, s, who="USER-X")
    mid = [m for m in ok(mx["owner"], "member_list", company_id=mx["A"])["members"]
           if m["user_id"] == mx["u"]["USER-X"].pk][0]
    ok(mx["owner"], "membership_change", company_id=mx["A"], membership_id=mid["membership_id"], action="REVOKE")
    res = manual(mx, "CPA-A", s, src)  # another member relays the inactive initiator's upload
    assert (res["run_status"], res["reason"]) == ("REJECTED_STALE", "INITIATOR"), res
    assert unbound(s["run_id"], src)


@finding("R14-B01")
def test_r14_b01_the_initiator_on_its_connection_of_a_live_run_still_binds_its_response(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)
    res = manual(mx, "USER-A", s, src)
    assert res["accepted"] is True and run_state(s["run_id"]) == ("SUCCEEDED", None, src)
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'RUN_MANUAL_RESPONSE' "
                     "AND detail->>'source_id' = %s", [src])[0][0] == 1


@finding("R14-B01")
def test_r14_b01_a_direct_core_call_cannot_bind_another_source_or_supply_another_output(mx):
    """The core is reachable by the runtime role; for a manual run it applies the source eligibility rules and takes
    the output from the source itself, whatever the caller passes."""
    s = start(mx, task(mx), provider="MANUAL")
    stranger = response_source(mx, s, who="CPA-A")  # not the initiator's upload
    own = response_source(mx, s)  # the initiator's upload
    cred = cred_of(mx["u"]["USER-A"])

    def core(source, output):
        with psycopg.connect(app_dsn()) as conn:
            with conn.transaction():
                conn.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true), "
                             "set_config('app.connection_id', %s, true)",
                             [cred["user_id"], str(mx["A"]), cred["connection_id"]])
                return conn.execute("SELECT tfai_run_result_core(%s::jsonb, %s::uuid)", [json.dumps(
                    {"run_id": s["run_id"], "epoch": s["epoch"], "output": output}), source]).fetchone()[0]
    with pytest.raises(psycopg.Error) as e:
        core(stranger, {"drafts": []})
    assert e.value.diag.message_primary == "E-RUN-MANUAL-SOURCE"
    assert run_state(s["run_id"])[0] == "RUNNING" and unbound(s["run_id"], stranger)
    res = core(own, {"drafts": []})  # an output other than the source's is ignored: the source's drafts are written
    assert res["accepted"] is True and run_state(s["run_id"]) == ("SUCCEEDED", None, own), res
    assert super_sql("SELECT count(*) FROM tfai_proposal WHERE origin_run_id = %s", [s["run_id"]])[0][0] > 0


# ---------------------------------------------------------------- R16-B01
def observe(inst, company, source, result):
    """One custody observation of ``source`` on the restored instance (superuser, inside a bound Operator operation,
    as tests/conftest.super_bound_sql does on the main test database)."""
    binding_no = inst.sql("SELECT active_binding_no FROM tfai_custody_state WHERE source_id = %s", [source])[0][0]
    with psycopg.connect(inst.super_url(), autocommit=True) as conn:
        o = conn.execute("SELECT tfai_op_operation_open(%s::jsonb)", [json.dumps(
            {"paths": ["VERIFIER"], "company_id": str(company), "google_account": TEST_DRIVE_ACCOUNT,
             "client_projects": {"reader": TEST_PROJECTS[0], "writer": TEST_PROJECTS[1]}})]).fetchone()[0]
        with conn.transaction():
            conn.execute("SELECT tfai_op_operation_bind(%s::jsonb)", [json.dumps({"operation_id": o["operation_id"]})])
            conn.execute("INSERT INTO tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, "
                          "root_versions) VALUES (%s, %s, %s, clock_timestamp(), %s, %s::jsonb)",
                          [str(company), source, binding_no, result, json.dumps(inst.drive.root_versions(company))])
    return inst.sql("SELECT tfai_source_p_recoverable(%s)", [source])[0][0]


@finding("R16-B01")
def test_r16_b01_release_needs_the_fallback_match_evidence_recoverable(b19):
    b = b19["rbx"]
    p = b.p
    s1 = b.snapshot(b.entry(p, key=p["key"]))  # the MATCH made during quarantine
    assert [x["result"] for x in s1["readbacks"] if x["proposal_id"] == p["proposal_id"]] == ["MATCH"]
    s2 = b.snapshot([])  # another fresh snapshot, supplied for the release
    s1_src = b.i.sql("SELECT source_id::text FROM tfai_ledger_snapshot WHERE id = %s", [s1["snapshot_id"]])[0][0]
    assert observe(b.i, b.cid, s1_src, "UNAVAILABLE") is False  # the MATCH evidence is no longer recoverable
    r = release(b, snapshot_id=s2["snapshot_id"])
    assert (r["ok"], r.get("code")) == (False, "E-EVIDENCE-NOT-RECOVERABLE"), r
    assert quarantine(b) == "QUARANTINED"  # atomic: no check, no invalidation, no state change kept
    assert b.i.sql("SELECT count(*) FROM tfai_release_check WHERE company_id = %s", [b.cid])[0][0] == 0
    assert observe(b.i, b.cid, s1_src, "AVAILABLE") is True
    r = release(b, snapshot_id=s2["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED", r
    assert b.i.sql("SELECT snapshot_id::text FROM tfai_release_check WHERE company_id = %s AND check_kind = 'READBACK'",
                   [b.cid]) == [(s1["snapshot_id"],)]  # the intended fallback, now gated


# ---------------------------------------------------------------- D-15 records in the required-review list
D15 = ((14, 7400918045, 7401065207), (15, 7400918470, 7401072106), (16, 7400918841, 7401080069))
REV029 = (29, 7400326116, 7400599346)
REV030 = (30, 7402523270, 7409040249)


def real_list_with_d15():
    """The real chain up to REV-029 followed by the D-15 records REV-014 to REV-016 (requested together after
    REV-029, recorded in that order), read from the commit that stored them."""
    root, _, lst, gh = i5.real_reviews(28)
    store = subprocess.run(["git", "-C", str(root), "log", "--diff-filter=A", "--format=%H", "--",
                            "docs/reviews/independent/TFAI-MVP-REV-CHATGPT-016.md"], check=True,
                           capture_output=True, text=True).stdout.split()[-1]
    lst["records"][-1]["implementation_review"] = False
    for n, req_id, rec_id in (REV029,) + D15:
        rid = f"TFAI-MVP-REV-CHATGPT-0{n}"
        _, body = admission.stored_body(root, store, rid)
        gh.add(rec_id, body)
        gh.add(req_id, i5.real_request(n))
        lst["records"].append({"id": rid, "kind": "D16", "repository": i5.REPO, "pr": 10, "request_comment_id": req_id,
                               "record_comment_id": rec_id, "provenance_confirmed": True, "implementation_review": False})
    return root, store, lst, gh


@finding("D15-LIST")
def test_d15_records_reviewed_after_rev029_are_listed_in_review_order():
    root, store, lst, gh = real_list_with_d15()
    lst["records"][-1]["implementation_review"] = True  # REV-016 in the final position (REQUEST_CHANGES)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    problems = str(e.value).split("; ")
    assert not [x for x in problems if "review order" in x or "missing from the required-review list" in x
                or "differs" in x or "designat" in x], problems
    # what is really outstanding: the three D-15 blockers, which only a later implementation review can close
    assert {"R14-B01: latest disposition OPEN", "R14-B02: latest disposition OPEN",
            "R16-B01: latest disposition OPEN"} <= set(problems), problems


@finding("D15-LIST")
def test_d15_concurrent_requests_are_ordered_by_their_records():
    root, store, lst, gh = real_list_with_d15()
    lst["records"][-1]["implementation_review"] = True
    swapped = dict(lst, records=lst["records"][:-2] + [lst["records"][-1], lst["records"][-2]])  # 016 before 015
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, swapped, store, gh)
    assert "TFAI-MVP-REV-CHATGPT-015: not in review order" in str(e.value)
    # a record listed before a record that preceded it in time is refused, whatever the numbers say
    back = dict(lst, records=lst["records"][:-4] + [lst["records"][-3], lst["records"][-4]] + lst["records"][-2:])
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, back, store, gh)
    assert "TFAI-MVP-REV-CHATGPT-029: not in review order" in str(e.value)


@finding("D15-LIST")
def test_d15_the_real_chain_through_the_rev030_implementation_review_passes_every_review_check():
    """REV-030 (APPROVE of the D-15 corrections) as the final implementation review, checked at the commit that stored
    it: every record, request, designation, stored copy and order check passes and every blocker is CLOSED (H2-B06
    EXEMPT by D-12). A builder dry run with provenance assumed: the Owner's confirmation is still required."""
    root, _, lst, gh = real_list_with_d15()
    store = subprocess.run(["git", "-C", str(root), "log", "--diff-filter=A", "--format=%H", "--",
                            "docs/reviews/independent/TFAI-MVP-REV-CHATGPT-030.md"], check=True,
                           capture_output=True, text=True).stdout.split()[-1]
    n, req_id, rec_id = REV030
    rid = f"TFAI-MVP-REV-CHATGPT-0{n}"
    _, body = admission.stored_body(root, store, rid)
    gh.add(rec_id, body)
    gh.add(req_id, i5.real_request(n))
    lst["records"].append({"id": rid, "kind": "D16", "repository": i5.REPO, "pr": 10, "request_comment_id": req_id,
                           "record_comment_id": rec_id, "provenance_confirmed": True, "implementation_review": True})
    records, findings = admission.check_reviews(root, lst, store, gh)
    assert [r["id"] for r in records][-4:] == ["TFAI-MVP-REV-CHATGPT-014", "TFAI-MVP-REV-CHATGPT-015",
                                               "TFAI-MVP-REV-CHATGPT-016", rid]
    assert {f: findings[f] for f in ("R14-B01", "R14-B02", "R16-B01")} == dict.fromkeys(
        ("R14-B01", "R14-B02", "R16-B01"), "CLOSED")
    assert set(findings.values()) <= {"CLOSED", "EXEMPT"} and findings["H2-B06"] == "EXEMPT"


# ---------------------------------------------------------------- the Owner's review list after the final review
def _clone_with(tmp_path, base, files=None, moves=None, then=None):
    """A shared clone of this repository with one commit on ``base``: ``moves`` (old -> new, git mv) and ``files``
    (path -> text); ``then`` (path -> text) is a second commit. Returns (clone, head)."""
    root = settings.BASE_DIR
    clone = tmp_path / "clone"
    subprocess.run(["git", "clone", "-q", "--shared", "--no-checkout", str(root), str(clone)], check=True)
    run = lambda *a: subprocess.run(["git", "-C", str(clone), *a], check=True, capture_output=True, text=True).stdout
    run("checkout", "-q", "--detach", base)
    for step in ({"moves": moves or {}, "files": files or {}}, {"moves": {}, "files": then or {}}):
        if not step["moves"] and not step["files"]:
            continue
        for old, new in step["moves"].items():
            (clone / new).parent.mkdir(parents=True, exist_ok=True)
            run("mv", old, new)
        for rel, text in step["files"].items():
            (clone / rel).parent.mkdir(parents=True, exist_ok=True)
            if isinstance(text, bytes):
                (clone / rel).write_bytes(text)
            else:
                (clone / rel).write_text(text, encoding="utf-8")
        run("add", "-A")
        run("-c", "user.email=builder@synthetic.invalid", "-c", "user.name=Synthetic Builder", "commit", "-q", "-m", "x")
    return clone, run("rev-parse", "HEAD").strip()


def _chain_through_rev030(root):
    _, _, lst, gh = real_list_with_d15()
    n, req_id, rec_id = REV030
    rid = f"TFAI-MVP-REV-CHATGPT-0{n}"
    store = subprocess.run(["git", "-C", str(settings.BASE_DIR), "log", "--diff-filter=A", "--format=%H", "--",
                            f"docs/reviews/independent/{rid}.md"], check=True, capture_output=True,
                           text=True).stdout.split()[-1]
    _, body = admission.stored_body(settings.BASE_DIR, store, rid)
    gh.add(rec_id, body)
    gh.add(req_id, i5.real_request(n))
    lst["records"].append({"id": rid, "kind": "D16", "repository": i5.REPO, "pr": 10, "request_comment_id": req_id,
                           "record_comment_id": rec_id, "provenance_confirmed": True, "implementation_review": True})
    return lst, gh, store


@finding("OWNER-LIST")
def test_the_owner_review_list_may_be_saved_after_the_final_review(tmp_path):
    """The list is the Owner's configuration, approved by its SHA-256 typed at admission; it names the final
    implementation review, so it can only be completed after that review. Saving it after the reviewed commit is not
    an unreviewed change; any other file outside the successor paths still is."""
    lst, gh, store = _chain_through_rev030(settings.BASE_DIR)
    clone, tested = _clone_with(tmp_path, store, {"governance/admission/REQUIRED_REVIEWS.json": json.dumps(lst)})
    records, findings = admission.check_reviews(clone, lst, tested, gh)
    assert records[-1]["id"] == "TFAI-MVP-REV-CHATGPT-030" and set(findings.values()) <= {"CLOSED", "EXEMPT"}
    for other in ("governance/admission/REQUIRED_REVIEWS.json.bak", "governance/admission/OTHER.json",
                  "operations/admission.py"):
        clone2, tested2 = _clone_with(tmp_path / other.replace("/", "_"), store, {other: "changed\n"})
        with pytest.raises(admission.AdmissionRefused) as e:
            admission.check_reviews(clone2, lst, tested2, gh)
        assert f"unreviewed change after TFAI-MVP-REV-CHATGPT-030: ['{other}']" in str(e.value), other


@finding("R31-B01")
def test_r31_b01_a_path_renamed_onto_the_list_or_named_like_it_is_still_an_unreviewed_change(tmp_path, monkeypatch):
    """The list path is absent at the reviewed commit, so a tracked file moved onto it is a 100% rename; the old path
    must still count. A path that differs from the list only by whitespace is another path."""
    lst, gh, store = _chain_through_rev030(settings.BASE_DIR)
    target = "governance/admission/REQUIRED_REVIEWS.json"
    for i, old in enumerate(("governance/decisions/TFAI-DEC-MVP-DEV-06G.md", "operations/admission.py")):
        clone, tested = _clone_with(tmp_path / f"mv{i}", store, moves={old: target})
        with pytest.raises(admission.AdmissionRefused) as e:
            admission.check_reviews(clone, lst, tested, gh)
        assert f"unreviewed change after TFAI-MVP-REV-CHATGPT-030: ['{old}']" in str(e.value), (old, str(e.value))
    for i, name in enumerate((" " + target, target + " ", "governance/admission/REQUIRED_REVIEWS.json\t")):
        clone, tested = _clone_with(tmp_path / f"ws{i}", store, files={target: "{}\n", name: "{}\n"})
        with pytest.raises(admission.AdmissionRefused) as e:
            admission.check_reviews(clone, lst, tested, gh)
        assert f"unreviewed change after TFAI-MVP-REV-CHATGPT-030: [{name!r}]" in str(e.value), (name, str(e.value))
    # controls: the list added, then modified, is allowed; a failed diff refuses
    clone, tested = _clone_with(tmp_path / "mod", store, files={target: "{}\n"}, then={target: '{"records": []}\n'})
    assert admission.check_reviews(clone, lst, tested, gh)[0][-1]["id"] == "TFAI-MVP-REV-CHATGPT-030"
    real_git = admission.git

    def failing_diff(root, *args):
        if "diff" in args:
            raise subprocess.CalledProcessError(128, ["git", *args])
        return real_git(root, *args)
    monkeypatch.setattr(admission, "git", failing_diff)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(clone, lst, tested, gh)
    assert "unreviewed change after TFAI-MVP-REV-CHATGPT-030" in str(e.value)


@finding("R31-N01")
def test_r31_n01_the_saved_owner_list_itself_passes_every_review_check(tmp_path):
    """The exact saved list (governance/admission/REQUIRED_REVIEWS.json, as completed: every record, the last one the
    final implementation review, provenance as confirmed by the Owner), served by a fake GitHub with the real request
    and record comments, at a commit that adds the list to the commit storing that final record. REV-012, which the
    reconstructed real-chain helper also lists, is not in the saved list: it is not a D-15 record and its restore
    findings have the REV-016/REV-030 dispositions. R32-N01: REV-031 (REQUEST_CHANGES) and REV-032 are kept in order."""
    saved = json.loads((settings.BASE_DIR / "governance/admission/REQUIRED_REVIEWS.json").read_text())
    ids = [r["id"] for r in saved["records"]]
    final = [r for r in saved["records"] if r.get("implementation_review")]  # noqa: the one final review
    assert len(final) == 1 and final[0] is saved["records"][-1]
    assert "TFAI-MVP-REV-CHATGPT-012" not in ids and all(r["provenance_confirmed"] is True for r in saved["records"])
    assert ids.index("TFAI-MVP-REV-CHATGPT-031") + 1 == ids.index("TFAI-MVP-REV-CHATGPT-032")
    assert {"R31-B01", "R14-B01", "R14-B02", "R16-B01"} <= set(saved["findings"])
    # the admission situation: the final review's reviewed commit plus only successor-path content (the stored records
    # and requests of this tree) and the list; holds before and after the next review is appended
    base = settings.BASE_DIR

    def stored(rid):
        header, _, body = (base / f"docs/reviews/independent/{rid}.md").read_bytes().decode("utf-8").partition("\n")
        assert admission.sha256(body) in header
        return body
    reviewed = admission.single_reviewed_commit(stored(final[0]["id"]))
    gh = i5.FakeGitHub()
    files = {"governance/admission/REQUIRED_REVIEWS.json": json.dumps(saved)}
    for r in saved["records"]:
        if r["kind"] == "D16":
            rid = r["id"]
            gh.add(r["request_comment_id"],
                   i5.real_request(int(rid.rsplit("-", 1)[1]) if rid.startswith("TFAI-MVP-REV-CHATGPT-") else rid))
            gh.add(r["record_comment_id"], stored(r["id"]))
            files[f"docs/reviews/independent/{r['id']}.md"] = (base / f"docs/reviews/independent/{r['id']}.md").read_bytes()
    clone, tested = _clone_with(tmp_path, reviewed, files=files)
    got, findings = admission.check_reviews(clone, saved, tested, gh)
    assert [g["id"] for g in got] == ids
    assert set(findings.values()) <= {"CLOSED", "EXEMPT"} and findings["H2-B06"] == "EXEMPT"
    assert findings["H2M-B01"] == "CLOSED" and findings["R31-B01"] == "CLOSED"


# ---------------------------------------------------------------- traceability
def test_every_d15_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
