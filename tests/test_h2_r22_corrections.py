"""REV-022 corrections (TFAI-MVP-REV-CHATGPT-022): one or more regression cases per finding H2I-B01 to H2I-B08,
each traced with ``@finding`` (advice H2I-N01). Every case asserts the refusal and that nothing changed.
The Worker side of H2I-B06 is in worker/test/worker.test.mjs (cases named with the finding ID).
Synthetic data only."""
import hashlib
import io
import json
import os
import re
import secrets
import threading
import time
import uuid
from pathlib import Path

import psycopg
import pytest
from django.core.management import CommandError, call_command

from sources import custody
from sources.management import _custody_cli as cli

from . import h2
from .conftest import TEST_DRIVE_ACCOUNT, app_dsn, migrator_dsn, record_test_compliance, super_dsn, super_sql
from .fixtures import make_user
from .mcp import call, cred_of
from .test_b03_membership import create_self, grant, http
from .test_h2_i2_custody import BUDGET
from . import test_h2_i5_admission as i5
from .test_h2_i5_admission import D16_ID, PRE_ID, RELEASE_ID, FakeGitHub, place, record_text, release_record
from .test_worker import pending_proposals
from . import test_h2_i3_export as i3
from .fake_drive import FakeWriter
from operations import admission

FINDINGS = [f"H2I-B0{i}" for i in range(1, 9)]
reviews, db = i5.reviews, i5.db  # fixtures shared with the I-5 module
TRACE = {}


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


def op(sql, *params):
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
        return conn.execute(sql, params).fetchone()[0]


def app(sql, *params):
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute(sql, params).fetchone()[0]


def binding():
    b = op("SELECT tfai_op_instance_binding()")
    return {"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"],
            "schema_head_min": b["schema_head"], "schema_head_max": b["schema_head"], "deploy_epoch": b["deploy_epoch"],
            "data_class": b["data_class"]}


def sha(s):
    return hashlib.sha256(s.encode()).hexdigest()


def web(fn, *args):
    return app(f"SELECT {fn}(%s::jsonb{', %s' * len(args)})", json.dumps(binding()), *args)


def web_call(token, tool, **inp):
    return app("SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)", json.dumps(binding()), sha(token), tool,
               json.dumps(inp))


def channels(since):
    return super_sql("SELECT detail->>'channel', detail->>'client_id', subject_ref, company_id::text, actor_user_id "
                     "FROM tfai_audit_event WHERE action = 'CALL_CHANNEL' AND id > %s ORDER BY id", [since])


def last_audit():
    return super_sql("SELECT coalesce(max(id), 0) FROM tfai_audit_event")[0][0]


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_r22")
    u = {k: make_user(k, tmp) for k in ("OWNER-R", "USER-WK", "OWNER-WK", "STRANGER-R")}
    grant(u["OWNER-WK"], "COMPANY_CREATE")
    a = create_self(u["OWNER-WK"], "CO-R22 Synthetic")
    proposals = pending_proposals(u, a)
    sub = f"google-r22-{secrets.token_hex(6)}"
    op("SELECT tfai_op_identity_bind(%s::jsonb)",
       json.dumps({"email": u["OWNER-WK"].email, "subject_sha256": sha(sub), "bound_by": "operator"}))
    # REV-023 H2I-B05: a drill starts on the recorded deployment of the running release
    call_command("tfai_deployment_record", release_record=str(release_record(tmp, "a" * 40)),
                 worker_version_id="synthetic-r22", stdout=io.StringIO())
    out = io.StringIO()
    call_command("tfai_drill", "create", actor=u["OWNER-WK"].email, stdout=out)
    return {"u": u, "A": a, "owner": u["OWNER-WK"], "user": u["USER-WK"], "proposals": proposals, "sub": sub,
            "drill": out.getvalue().split()[1], "tmp": tmp}


def session(fx):
    token = secrets.token_hex(16)
    r = web("tfai_web_session_open", sha(fx["sub"]), sha(token), sha("csrf" + token))
    assert r["ok"], r
    return token


def maintenance(on):
    call_command("tfai_maintenance", **({"on": True} if on else {"off": True}), stdout=io.StringIO())


# ---------------------------------------------------------------- H2I-B07 channel record
@finding("H2I-B07")
def test_there_is_no_separate_channel_writer_for_the_runtime(fx):
    with pytest.raises(psycopg.errors.UndefinedFunction):
        app("SELECT tfai_api_channel_record('{}'::jsonb, 'x', '{}'::jsonb, 'APP')")
    assert not super_sql("SELECT 1 FROM pg_proc WHERE proname = 'tfai_api_channel_record'")


@finding("H2I-B07")
def test_a_channel_is_recorded_only_with_a_successful_write_in_its_verified_context(fx):
    """REV-023: through the channel entry points (the shared dispatcher takes no channel argument)."""
    o, a = fx["owner"], fx["A"]
    before = last_audit()
    batch = str(uuid.uuid4())

    def bound(who, tool, inp):
        return app("SELECT tfai_api_call_bound(%s::jsonb, %s, %s::jsonb, %s::jsonb)", json.dumps(binding()), tool,
                   json.dumps({**cred_of(who), "client_id": "claude-client"}), json.dumps(inp))

    # a company the caller is not a member of: refused, no channel, nothing written
    assert bound(fx["u"]["STRANGER-R"], "source_batch_open", {"company_id": str(a), "batch_id": batch})["code"] == \
        "E-NOT-FOUND"
    # APP without a live web session: refused before the tool runs
    assert web_call("no-session", "company_list")["code"] == "E-WEB-SESSION"
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    # reads and unbound (local runtime) calls record no channel
    assert bound(o, "company_list", {})["ok"]
    assert call(o, "source_batch_open", company_id=str(a), batch_id=str(uuid.uuid4()))["ok"]
    assert channels(before) == []
    # a successful write: one record, the authenticated actor and the validated company of the action
    assert bound(o, "source_batch_open", {"company_id": str(a), "batch_id": batch})["ok"]
    assert channels(before) == [("MCP", "claude-client", "tool:source_batch_open", str(a), o.pk)]


# ---------------------------------------------------------------- H2I-B08 maintenance fence
@finding("H2I-B08")
def test_maintenance_fences_every_runtime_write_entry_point(fx):
    state, browser = sha(secrets.token_hex(8)), sha(secrets.token_hex(8))
    nonce, verifier = secrets.token_urlsafe(16), secrets.token_urlsafe(32)
    assert web("tfai_web_login_begin", state, browser, nonce, verifier)["ok"]  # started before maintenance
    used = super_sql("SELECT coalesce(sum(used), 0) FROM tfai_dcr_day")[0][0]
    sessions = super_sql("SELECT count(*) FROM tfai_web_session")[0][0]
    maintenance(True)
    try:
        assert app("SELECT tfai_dcr_reserve(%s::jsonb)", json.dumps(binding()))["code"] == "E-MAINTENANCE"
        assert web("tfai_web_login_begin", sha("s2"), browser, nonce, verifier)["code"] == "E-MAINTENANCE"
        assert web("tfai_web_login_take", state, browser)["code"] == "E-MAINTENANCE"
        assert web("tfai_web_session_open", sha(fx["sub"]), sha("t-maint"), sha("c-maint"))["code"] == "E-MAINTENANCE"
        assert app("SELECT tfai_api_signin_bound(%s::jsonb, 'GOOGLE', %s, '')", json.dumps(binding()),
                   sha(fx["sub"]))["code"] == "E-MAINTENANCE"
        assert app("SELECT tfai_api_call_bound(%s::jsonb, 'source_batch_open', %s::jsonb, %s::jsonb)",
                   json.dumps(binding()), json.dumps({**cred_of(fx["owner"]), "client_id": "claude-client"}),
                   json.dumps({"company_id": str(fx["A"]), "batch_id": str(uuid.uuid4())}))["code"] == "E-MAINTENANCE"
        assert app("SELECT tfai_health(%s::jsonb)", json.dumps(binding()))["ok"]  # the read-only health path stays
        assert super_sql("SELECT coalesce(sum(used), 0) FROM tfai_dcr_day")[0][0] == used
        assert super_sql("SELECT count(*) FROM tfai_web_session")[0][0] == sessions
    finally:
        maintenance(False)
    assert web("tfai_web_login_take", state, browser)["ok"]  # the fenced take did not consume the state


@finding("H2I-B08")
def test_the_maintenance_transition_waits_for_an_in_flight_runtime_write(fx):
    conn = psycopg.connect(app_dsn())
    try:
        r = conn.execute("SELECT tfai_dcr_reserve(%s::jsonb)", [json.dumps(binding())]).fetchone()[0]
        assert r["ok"]  # holds the shared lock until commit
        done = threading.Event()
        t = threading.Thread(target=lambda: (maintenance(True), done.set()))
        t.start()
        time.sleep(0.7)
        assert not done.is_set(), "the transition must wait for the in-flight write"
        conn.commit()
        t.join(10)
        assert done.is_set()
        assert app("SELECT tfai_dcr_reserve(%s::jsonb)", json.dumps(binding()))["code"] == "E-MAINTENANCE"
    finally:
        conn.close()
        maintenance(False)


# ---------------------------------------------------------------- H2I-B06 web login and session
@finding("H2I-B06")
def test_the_login_state_belongs_to_the_browser_that_started_it(fx):
    state, mine, other = sha(secrets.token_hex(8)), sha(secrets.token_hex(8)), sha(secrets.token_hex(8))
    assert web("tfai_web_login_begin", state, mine, secrets.token_urlsafe(16), secrets.token_urlsafe(32))["ok"]
    assert web("tfai_web_login_take", state, other)["code"] == "E-WEB-STATE"
    assert web("tfai_web_login_take", state, mine)["code"] == "E-WEB-STATE"  # consumed by the mismatched attempt
    assert web("tfai_web_login_begin", sha("x"), "not-a-hash", secrets.token_urlsafe(16),
               secrets.token_urlsafe(32))["code"] == "E-INPUT"


@finding("H2I-B06")
def test_the_web_call_takes_its_identity_from_the_live_session_and_offers_only_approval_tools(fx):
    token = session(fx)
    cos = web_call(token, "company_list")
    assert cos["ok"] and str(fx["A"]) in {c["company_id"] for c in cos["companies"]}
    assert web_call(token, "source_batch_open", company_id=str(fx["A"]), batch_id=str(uuid.uuid4()))["code"] == \
        "E-UNKNOWN-TOOL"
    assert web_call("forged", "company_list")["code"] == "E-WEB-SESSION"
    web("tfai_web_session_close", sha(token))
    p = fx["proposals"][1]
    before = super_sql("SELECT status, lock_version FROM tfai_proposal WHERE id = %s", [p])[0]
    r = web_call(token, "proposal_decide", company_id=str(fx["A"]), proposal_id=p, lock_version=before[1],
                 version_no=1, content_sha256="0" * 64, decision="APPROVE")
    assert r["code"] == "E-WEB-SESSION"
    assert super_sql("SELECT status, lock_version FROM tfai_proposal WHERE id = %s", [p])[0] == before


@finding("H2I-B06")
def test_a_sign_out_cannot_slip_between_the_session_check_and_the_decision(fx):
    token = session(fx)
    conn = psycopg.connect(app_dsn())
    try:
        r = conn.execute("SELECT tfai_web_call(%s::jsonb, %s, 'company_list', '{}'::jsonb)",
                         [json.dumps(binding()), sha(token)]).fetchone()[0]
        assert r["ok"]  # the session lock is held (shared) until this transaction ends
        done = threading.Event()
        t = threading.Thread(target=lambda: (web("tfai_web_session_close", sha(token)), done.set()))
        t.start()
        time.sleep(0.7)
        assert not done.is_set(), "sign-out waits for the call that already checked the session"
        conn.commit()
        t.join(10)
        assert done.is_set()
    finally:
        conn.close()
    assert web_call(token, "company_list")["code"] == "E-WEB-SESSION"
    token = session(fx)
    super_sql("UPDATE tfai_web_session SET expires_at = clock_timestamp() - interval '1 second' "
              "WHERE token_sha256 = %s", [sha(token)])
    assert web_call(token, "company_list")["code"] == "E-WEB-SESSION"


@finding("H2I-B06", "H2I-B07")
def test_an_app_decision_records_channel_app_in_its_transaction(fx):
    token = session(fx)
    p = fx["proposals"][1]
    g = web_call(token, "proposal_get", company_id=str(fx["A"]), proposal_id=p)
    before = last_audit()
    r = web_call(token, "proposal_decide", company_id=str(fx["A"]), proposal_id=p, lock_version=g["lock_version"],
                 version_no=g["version_no"], content_sha256=g["content_sha256"], decision="REJECT")
    assert r["ok"], r
    assert channels(before) == [("APP", "web-app", "tool:proposal_decide", str(fx["A"]), fx["owner"].pk)]


# ---------------------------------------------------------------- H2I-B05 drill company outside the runtime
@finding("H2I-B05")
def test_the_drill_company_is_outside_the_unbound_runtime_and_the_web_pages(fx):
    o, d = fx["owner"], fx["drill"]
    assert d not in {c["company_id"] for c in call(o, "company_list")["companies"]}
    for tool in ("source_list", "worklist"):
        assert call(o, tool, company_id=d)["code"] == "E-NOT-FOUND", tool
    c = http(o)
    assert d not in c.get("/companies/").content.decode()
    assert c.get(f"/c/{d}/").status_code == 404
    # the Operator path still reaches it (the drill runs there)
    assert super_sql("SELECT purpose FROM tfai_company WHERE id = %s", [d])[0][0] == "RECOVERY_DRILL"


# ---------------------------------------------------------------- H2I-B03 compliance
def reopen(fx, *paths):
    call_command("tfai_compliance_reopen", path=list(paths), reason="synthetic material change",
                 actor=fx["owner"].email, stdout=io.StringIO())


def decide(fx, tmp, **paths):
    d = {"paths": {p: paths.get(p, "PERMITTED") for p in ("CLAUDE_DRIVE_CONNECTOR", "VERIFIER", "EXPORT_WRITER",
                                                          "DATABASE_RETENTION", "INDEPENDENT_BACKUP",
                                                          "DISCONNECTION_HANDLING")},
         "google_account": paths.get("account", TEST_DRIVE_ACCOUNT),
         "cloud_project_ids": ["tfai-synthetic-reader", "tfai-synthetic-writer"],
         "documents": [{"url": "https://workspace.google.com/terms/", "version": "2026-11-24", "sha256": "a" * 64}],
         "lifecycle": {"accounting_retention": "statutory", "on_disconnection": "kept"}}
    f = tmp / f"d-{secrets.token_hex(3)}.json"
    f.write_text(json.dumps(d))
    call_command("tfai_compliance_decide", file=str(f), actor=fx["owner"].email, stdout=io.StringIO())


@pytest.fixture()
def guarded(monkeypatch):
    """Every Google client construction fails the test: the refusals below must come first."""
    def touched(*a, **k):
        raise AssertionError("a Google client was constructed before the compliance check")
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", TEST_DRIVE_ACCOUNT)
    monkeypatch.setattr(cli, "drive_client", touched)
    monkeypatch.setattr(cli, "writer_client", touched)
    yield
    record_test_compliance(super_dsn())  # leave every path PERMITTED for the following tests


COMMANDS = [("tfai_source_verify", {"batch": None, "report": True}), ("tfai_source_verify", {"batch": None, "actor": "x"}),
            ("tfai_source_sweep", {"company": None}), ("tfai_source_sweep", {"company": None, "restore": True}),
            ("tfai_source_recover", {"company": None, "source": str(uuid.uuid4()), "file": "/nonexistent",
                                     "copy_file_id": "c", "actor": "x"}),
            ("tfai_drive_root_register", {"company": None, "role": "INBOX", "folder_id": "f"}),
            ("tfai_export_root_init", {"company": None}), ("tfai_export_write", {"export": str(uuid.uuid4())}),
            ("tfai_export_finalize", {"export": str(uuid.uuid4()), "actor": "x"}),
            ("tfai_drive_login", {}), ("tfai_drive_login", {"writer": True})]


def run_all(fx, batch, expect, writer_only=False):
    for name, opts in COMMANDS:
        if writer_only and not name.startswith("tfai_export_") and not opts.get("writer"):
            continue
        if not writer_only and opts.get("writer"):
            continue  # the writer's sign-in needs only the writer path
        o = {k: (str(fx["A"]) if k == "company" else batch if k == "batch" else v) for k, v in opts.items()}
        with pytest.raises(CommandError, match=expect):
            call_command(name, **o, stdout=io.StringIO())


@finding("H2I-B03")
def test_every_command_refuses_before_any_google_call_when_its_path_is_not_permitted(fx, guarded):
    cand = h2.candidate(fx["user"], fx["A"], "b03.txt")
    reopen(fx, "VERIFIER")
    run_all(fx, cand["batch_id"], "E-COMPLIANCE-REOPENED")
    record_test_compliance(super_dsn())
    reopen(fx, "EXPORT_WRITER")
    run_all(fx, cand["batch_id"], "E-COMPLIANCE-REOPENED", writer_only=True)


@finding("H2I-B03")
def test_unresolved_and_undecided_paths_refuse_and_only_the_synthetic_drill_is_excepted(fx, guarded):
    cand = h2.candidate(fx["user"], fx["A"], "b03u.txt")
    decide(fx, fx["tmp"], VERIFIER="UNRESOLVED")
    run_all(fx, cand["batch_id"], "E-COMPLIANCE-UNRESOLVED")
    data = f"Synthetic {uuid.uuid4().hex}\n".encode()
    assert h2.op_code("tfai_op_source_verify_commit", h2.commit_payload(fx["A"], cand, data, "text/plain",
                                                                        text=data.decode())) == "E-COMPLIANCE-UNRESOLVED"
    # never decided: refused for an ordinary company; the drill passes only while the instance is SYNTHETIC
    with psycopg.connect(super_dsn()) as conn:
        conn.execute("SET LOCAL session_replication_role = replica")
        conn.execute("DELETE FROM tfai_compliance_event")

        def check(cid):
            conn.execute("SAVEPOINT s")
            try:
                conn.execute("SELECT tfai_op_compliance_check(%s::jsonb)",
                             [json.dumps({"path": "VERIFIER", "company_id": cid})])
                conn.execute("RELEASE SAVEPOINT s")
                return "ALLOWED"
            except psycopg.Error as e:
                conn.execute("ROLLBACK TO SAVEPOINT s")
                return str(e).split()[0]

        assert check(str(fx["A"])) == "E-COMPLIANCE-UNDECIDED"
        assert check(fx["drill"]) == "E-COMPLIANCE-UNDECIDED"  # the class is REAL here
        conn.execute("UPDATE tfai_instance SET data_class = 'SYNTHETIC' WHERE id = 1")
        assert check(fx["drill"]) == "ALLOWED"
        assert check(str(fx["A"])) == "E-COMPLIANCE-UNDECIDED"
        conn.rollback()
    assert super_sql("SELECT data_class FROM tfai_instance WHERE id = 1")[0][0] == "REAL"


@finding("H2I-B03")
def test_the_configuration_must_be_the_decisions_account_and_projects(fx, guarded, monkeypatch, tmp_path):
    cand = h2.candidate(fx["user"], fx["A"], "b03c.txt")
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", "other@synthetic.invalid")
    with pytest.raises(CommandError, match="E-COMPLIANCE-CONFIG"):
        call_command("tfai_source_verify", batch=cand["batch_id"], report=True)
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", TEST_DRIVE_ACCOUNT)
    other = tmp_path / "client.json"
    other.write_text(json.dumps({"installed": {"project_id": "another-project"}}))
    monkeypatch.setenv("TFAI_DRIVE_CLIENT_FILE", str(other))
    with pytest.raises(CommandError, match="E-COMPLIANCE-CONFIG: the reader"):
        call_command("tfai_source_verify", batch=cand["batch_id"], report=True)
    decide(fx, tmp_path, account="other@synthetic.invalid")  # a new decision for another account
    monkeypatch.setenv("TFAI_DRIVE_CLIENT_FILE", os.environ["TFAI_DRIVE_WRITER_CLIENT_FILE"].replace("WRITER_", ""))
    with pytest.raises(CommandError, match="E-COMPLIANCE-CONFIG: TFAI_DRIVE_ACCOUNT"):
        call_command("tfai_source_verify", batch=cand["batch_id"], report=True)


@finding("H2I-B03")
def test_the_commit_checks_every_credential_path_and_waits_for_a_concurrent_reopen(fx, guarded):
    a = fx["A"]
    reopen(fx, "VERIFIER")
    with pytest.raises(psycopg.Error, match="E-COMPLIANCE-REOPENED"):  # the EXPORTS root also needs the reader path
        h2.register_root(a, "EXPORTS")
    record_test_compliance(super_dsn())
    conn = psycopg.connect(migrator_dsn())
    try:
        r = conn.execute("SELECT tfai_op_compliance_check(%s::jsonb)",
                         [json.dumps({"path": "VERIFIER", "company_id": str(a)})]).fetchone()[0]
        assert r["status"] == "PERMITTED"  # the check holds the compliance lock (shared) to its commit
        done = threading.Event()
        t = threading.Thread(target=lambda: (reopen(fx, "VERIFIER"), done.set()))
        t.start()
        time.sleep(0.7)
        assert not done.is_set(), "a reopen waits for the transaction that already checked"
        conn.commit()
        t.join(10)
        assert done.is_set()
    finally:
        conn.close()
    with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-REOPENED"):
        custody.verify_batch(custody.OperatorDB(psycopg.connect(migrator_dsn(), autocommit=True)), None,
                             h2.candidate(fx["user"], a, "late.txt")["batch_id"], fx["owner"].email, None)


# ---------------------------------------------------------------- H2I-B04 admission review closure
def reviews_of(rv, lst=None, gh=None, tested=None):
    return admission.check_reviews(rv["repo"], lst or rv["list"], tested or rv["c2"], gh or rv["gh"])


def refused(rv, **kw):
    with pytest.raises(admission.AdmissionRefused) as e:
        reviews_of(rv, **kw)
    return str(e.value)


def with_record(rv, body):
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    gh.add(102, body)
    return gh


@finding("H2I-B04")
def test_the_d15_records_cannot_be_left_out_of_the_required_review_list(reviews):
    rv = reviews
    records, findings = reviews_of(rv)
    assert [r["id"] for r in records][1:5] == list(admission.MANDATORY_RECORDS)
    for rid in admission.MANDATORY_RECORDS:
        lst = {**rv["list"], "records": [r for r in rv["list"]["records"] if r["id"] != rid]}
        assert refused(rv, lst=lst) == f"{rid}: required by D-15 but missing from the required-review list"


@finding("H2I-B04")
def test_a_blocker_open_in_any_fetched_record_refuses_even_when_unlisted(reviews):
    rv = reviews
    msg = refused(rv, gh=with_record(rv, record_text(rv["c1"], "| H2I-B09 | OPEN |\n")))
    assert "H2I-B09: latest disposition OPEN" in msg  # not in the configured findings, refused all the same
    assert "H2I-N07" not in refused(rv, gh=with_record(rv, record_text(rv["c1"], "| H2I-N07 | OPEN |\n")))


@finding("H2I-B04")
def test_an_adverse_or_misplaced_implementation_review_refuses(reviews):
    rv = reviews
    body = record_text(rv["c1"]).replace("| Verdict | APPROVE |", "| Verdict | REQUEST_CHANGES |")
    assert "verdict REQUEST_CHANGES" in refused(rv, gh=with_record(rv, body))
    body = record_text(rv["c1"]).replace("| Verdict | APPROVE |\n", "")
    assert "verdict missing" in refused(rv, gh=with_record(rv, body))
    recs = rv["list"]["records"]
    assert "must be the last record" in refused(rv, lst={**rv["list"], "records": [recs[-1], *recs[:-1]]})


@finding("H2I-B04")
def test_not_reopened_never_establishes_a_closure_no_earlier_record_made(reviews):
    rv = reviews
    lst = {**rv["list"], "records": [r for r in rv["list"]["records"] if r["id"] != PRE_ID]}
    assert "H2-B01: latest disposition NOT_ESTABLISHED" in refused(rv, lst=lst)


@finding("H2I-B04")
def test_the_request_must_designate_exactly_the_reviewed_commit(reviews):
    rv = reviews
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\nSee {rv['c1']} (mentioned only).\n")
    assert "does not designate" in refused(rv, gh=gh)
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\n**Commit to review:** `{rv['c0'][:7]}`\n")
    assert "designates another commit" in refused(rv, gh=gh)
    # an abbreviated id that names two commits is refused, not guessed: empty commits until two share a prefix
    import subprocess
    repo, pair, n = rv["repo"], None, 0
    while pair is None:  # one git fast-import per 1000 empty commits on a side branch
        stream = "".join(f"commit refs/heads/synthetic\ncommitter b <b@synthetic.invalid> {n + k} +0000\ndata 1\nx\n\n"
                         for k in range(1000))
        subprocess.run(["git", "-C", str(repo), "fast-import", "--quiet", "--force"], input=stream.encode(), check=True)
        n += 1000
        shas = sorted(i5.gitc(repo, "rev-list", "--all").split())
        pair = next(((a, b) for a, b in zip(shas, shas[1:]) if a[:4] == b[:4]), None)
    c, other = pair
    with pytest.raises(admission.AdmissionRefused, match="ambiguous"):
        admission.resolve_commit(repo, c[:4])
    assert admission.resolve_commit(repo, c) == c and admission.resolve_commit(repo, other[:12]) == other


# ---------------------------------------------------------------- H2I-B05 drill certification and linkage
def drill_setup(fx, db, n=1):
    o = fx["owner"]
    out = io.StringIO()
    call_command("tfai_drill", "create", actor=o.email, stdout=out)
    cid = out.getvalue().split()[1]
    backup = fx["tmp"] / f"b05-{secrets.token_hex(3)}"
    backup.mkdir()
    srcs = []
    for i in range(n):
        d = f"Synthetic B05 {i} {uuid.uuid4().hex}\n".encode()
        inbox, copy = place(cid, d)
        out = io.StringIO()
        call_command("tfai_drill", "candidate", company=cid, name=f"b{i}.txt", media_type="text/plain",
                     inbox_file_id=inbox, copy_file_id=copy, stdout=out)
        sid, batch = (w.split("=")[1] for w in out.getvalue().split()[1:3])
        assert custody.verify_batch(db, h2.MAIN.fake, batch, o.email, BUDGET)[0]["integrity"] == "VERIFIED"
        (backup / f"b{i}.txt").write_bytes(d)
        srcs.append({"sid": sid, "copy": copy, "data": d, "file": backup / f"b{i}.txt"})
    return cid, backup, srcs


def attest(fx, cid, directory):
    m = directory / f"manifest-{secrets.token_hex(3)}.json"
    call_command("tfai_backup_manifest", company=cid, dir=str(directory), out=str(m), stdout=io.StringIO())
    call_command("tfai_backup_attest", company=cid, manifest=str(m), actor=fx["owner"].email, stdout=io.StringIO())


def recover_all(fx, db, cid, srcs):
    versions = h2.root_versions(cid)
    for s in srcs:
        good = h2.MAIN.fake.add_file(h2.fid("rc"), h2.roots(cid)["PROCESSED"]["folder_id"], s["data"], "text/plain")
        custody.recover(db, h2.MAIN.fake, cid, s["sid"], s["file"], good, fx["owner"].email, versions)


def record_drill(fx, cid):
    out = io.StringIO()
    call_command("tfai_drill", "record", company=cid, actor=fx["owner"].email, release_id=RELEASE_ID, stdout=out)
    return json.loads(out.getvalue().splitlines()[-1])


@finding("H2I-B05")
def test_a_drill_needs_an_observed_loss_after_the_backup_before_its_recovery(fx, db):
    call_command("tfai_deployment_record", release_record=str(release_record(fx["tmp"], "a" * 40)),
                 worker_version_id="synthetic-b05", stdout=io.StringIO())
    cid, backup, srcs = drill_setup(fx, db)
    attest(fx, cid, backup)
    recover_all(fx, db, cid, srcs)  # a recovery with nothing lost
    with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE: no loss"):
        record_drill(fx, cid)
    assert not super_sql("SELECT 1 FROM tfai_drill_receipt WHERE company_id = %s", [cid])


@finding("H2I-B05")
def test_a_drill_is_tied_to_the_backup_it_restored_from_and_admission_to_that_backup(fx, db):
    cid, backup, srcs = drill_setup(fx, db)
    attest(fx, cid, backup)
    for s in srcs:
        h2.MAIN.fake.trash(s["copy"])
    h2.MAIN.sweep(cid)
    recover_all(fx, db, cid, srcs)
    empty = fx["tmp"] / f"empty-{secrets.token_hex(3)}"
    empty.mkdir()
    attest(fx, cid, empty)  # a later attestation that does not hold the drill sources
    with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE: the backup does not hold"):
        record_drill(fx, cid)
    attest(fx, cid, backup)  # attested again after the recovery: the loss came before it, so nothing certifies
    with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE: no loss"):
        record_drill(fx, cid)
    # a complete drill, then a later attestation of the drill company makes the admission state stale
    cid, backup, srcs = drill_setup(fx, db)
    attest(fx, cid, backup)
    for s in srcs:
        h2.MAIN.fake.trash(s["copy"])
    h2.MAIN.sweep(cid)
    recover_all(fx, db, cid, srcs)
    r = record_drill(fx, cid)
    st = op("SELECT tfai_op_admission_state()")
    assert st["drill_receipt"]["id"] == r["drill_receipt_id"] and st["backup_attestation"]["latest_of_company"]
    assert st["drill_receipt"]["deployment_id"] == st["deployment"]["id"] == r["deployment_id"]
    attest(fx, cid, backup)
    assert op("SELECT tfai_op_admission_state()")["backup_attestation"]["latest_of_company"] is False


# ---------------------------------------------------------------- H2I-B01 live chains and registry serialization
DRIVE = h2.MAIN.fake


def two_companies(fx):
    a = create_self(fx["owner"], f"CO-B01-A-{uuid.uuid4().hex[:6]} Synthetic")
    b = create_self(fx["owner"], f"CO-B01-B-{uuid.uuid4().hex[:6]} Synthetic")
    return a, b, h2.roots(a), h2.roots(b)


@finding("H2I-B01")
def test_an_ancestor_moved_under_another_companys_root_between_m1_and_m2_is_seen(fx, db):
    a, b, ra, rb = two_companies(fx)
    folder = ra["PROCESSED"]["chain"][1]  # the parent of A's PROCESSED root
    home = DRIVE.nodes[folder]["parents"][0]
    first, second = (h2.candidate(fx["owner"], a, f"b01-{i}.txt") for i in range(2))
    batch = first["batch_id"]
    second = h2.candidate(fx["owner"], a, "b01-2.txt", batch_id=batch)
    for c in (first, second):
        d = f"Synthetic B01 {uuid.uuid4().hex}\n".encode()
        DRIVE.add_file(c["inbox_file_id"], ra["INBOX"]["folder_id"], d, "text/plain")
        DRIVE.add_file(c["copy_file_id"], ra["PROCESSED"]["folder_id"], d, "text/plain")
    # after the first copy's bytes are read (between its M1 and M2), A's PROCESSED ancestor moves under B's root
    DRIVE.on_download[first["copy_file_id"]] = lambda f: f.move(folder, rb["PROCESSED"]["folder_id"])
    try:
        res = {r["source_id"]: r for r in custody.verify_batch(db, DRIVE, batch, fx["owner"].email, BUDGET)}
    finally:
        DRIVE.move(folder, home)
    reasons = {sid: r["reason"] for sid, r in res.items()}
    assert reasons[first["source_id"]] == "E-VERIFY-UNSTABLE"  # M2 read its chain live
    assert reasons[second["source_id"]] == "E-VERIFY-CHAIN"  # the next file too: two registered roots above it
    assert all(r["integrity"] == "REJECTED" for r in res.values())


@finding("H2I-B01")
def test_a_root_registration_waits_for_a_commit_that_already_checked_chains(fx):
    a, b, ra, rb = two_companies(fx)
    conn = psycopg.connect(super_dsn())  # stands in for an Operator commit between its chain check and its end
    try:
        v = conn.execute("SELECT tfai_chain_root_version(%s, 'PROCESSED', %s::jsonb)",
                         [str(a), json.dumps(ra["PROCESSED"]["chain"])]).fetchone()[0]
        assert v == 1  # the check holds the registry lock (shared) to its commit
        done = threading.Event()
        t = threading.Thread(target=lambda: (h2.register_root(a, "INBOX"), done.set()))
        t.start()
        time.sleep(0.7)
        assert not done.is_set(), "a registration waits for the transaction that checked the registry"
        conn.commit()
        t.join(10)
        assert done.is_set()
    finally:
        conn.close()
    assert h2.root_versions(a)["INBOX"] == 2


# ---------------------------------------------------------------- H2I-B02 export authorization and failures
@pytest.fixture()
def ex(fx, db):
    return {"u": {"OWNER": fx["owner"]}, "db": db, "w": FakeWriter(DRIVE), "n": [0], "acct": {}}


def entries(eid):
    return super_sql("SELECT count(*) FROM tfai_export_entry WHERE export_id = %s", [eid])[0][0]


@finding("H2I-B02")
def test_a_resumed_upload_into_a_destination_moved_out_of_the_root_writes_nothing(ex):
    cid = i3.company(ex, "B02M")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    ex["w"].fail_upload = 2  # interrupted after the first upload
    with pytest.raises(Exception):
        i3.write(ex, eid)
    dest = i3.get(ex, eid)["destination"]["folder_id"]
    DRIVE.move(dest, h2.MY_DRIVE)  # still writable by the writer, but no longer under the EXPORTS root
    before, uploads = entries(eid), ex["w"].uploads
    with pytest.raises(custody.CustodyError, match="E-EXPORT-DESTINATION-MOVED"):
        i3.write(ex, eid)
    assert (entries(eid), ex["w"].uploads) == (before, uploads)


@finding("H2I-B02")
def test_a_destination_of_a_replaced_root_generation_receives_nothing(ex):
    cid = i3.company(ex, "B02R")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    ex["w"].fail_upload = 2
    with pytest.raises(Exception):
        i3.write(ex, eid)
    custody._register_root(ex["db"], DRIVE, cid, "EXPORTS", ex["w"].create_folder("new-exports", "root"), "op")
    before, uploads = entries(eid), ex["w"].uploads
    with pytest.raises(custody.CustodyError, match="E-EXPORT-ROOT-CHANGED"):
        i3.write(ex, eid)
    assert (entries(eid), ex["w"].uploads) == (before, uploads)


@finding("H2I-B02")
def test_a_source_copy_is_exported_only_under_the_full_verifier_contract(ex):
    cid = i3.company(ex, "B02S")
    sid = i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    item = next(i for i in i3.get(ex, eid)["items"] if i["item"] == sid)
    folder = DRIVE.nodes[item["copy_file_id"]]["parents"][0]
    DRIVE.on_download[item["copy_file_id"]] = lambda f: f.move(item["copy_file_id"], h2.MY_DRIVE)  # moved mid-read
    try:
        out = {r["item"]: r for r in i3.write(ex, eid)["items"]}
    finally:
        DRIVE.move(item["copy_file_id"], folder)
    assert out[sid]["ok"] is False and out[sid]["reason"].startswith("E-VERIFY-UNSTABLE")
    assert not super_sql("SELECT 1 FROM tfai_export_entry WHERE export_id = %s AND item = %s", [eid, sid])


@finding("H2I-B02")
def test_a_failed_readback_is_recorded_and_ends_an_earlier_success(ex):
    cid = i3.company(ex, "B02F")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    i3.write(ex, eid)
    assert i3.finalize(ex, eid)["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    assert super_sql("SELECT tfai_export_package_current(%s, %s)", [str(cid), eid])[0][0] is True
    it = next(i for i in i3.get(ex, eid)["items"] if i["item"] == "PACKAGE")
    gone = it["entry"]["dest_file_id"]
    del DRIVE.nodes[gone]  # the uploaded file disappears
    # an interrupted finalization: its readback of the gone file runs, the completion step never does
    with custody.operation(ex["db"], ["EXPORT_WRITER", "VERIFIER"], export_id=eid):  # REV-023: a bound operation
        r = custody._readback(ex["db"], custody.Chains(DRIVE), eid, "PACKAGE", it["entry"]["generation"], gone,
                              str(uuid.uuid4()))
    assert r["ok"] is False and r["reason"] == "E-EXPORT-READBACK-NOT_FOUND" and r["readback_id"]
    assert super_sql("SELECT tfai_export_package_current(%s, %s)", [str(cid), eid])[0][0] is False
    assert next(i for i in i3.get(ex, eid)["items"] if i["item"] == "PACKAGE")["readback_current"] is False


# ---------------------------------------------------------------- traceability (H2I-N01)
def test_every_rev022_finding_has_regression_cases():
    worker = Path(__file__).resolve().parent.parent / "worker" / "test" / "worker.test.mjs"
    in_worker = set(re.findall(r"H2I-B0[1-8]", worker.read_text(encoding="utf-8")))
    missing = [f for f in FINDINGS if f not in TRACE and f not in in_worker]
    assert not missing, f"no regression case for {missing}"
