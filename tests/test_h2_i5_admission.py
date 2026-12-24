"""H-2 I-5 (DEV-06G): data-class gate (design rev 6 §4.2, D-07), recovery drill (§11.1), compliance decision and
reopen (§11.2), deployment record and real-data admission with H2R6-N03 (§11.3), web-app sessions and the call
channel (§13), database and Operator side. The Worker side of the web app is in worker/test/worker.test.mjs.
Test databases run in class REAL (tests/conftest.py ``set_data_class``); every test here that changes the class,
the compliance record or the epoch restores a working state before it ends. Synthetic data only."""
import hashlib
import io
import json
import secrets
import subprocess
import uuid
from pathlib import Path

import psycopg
import pytest
from django.conf import settings
from django.core.management import CommandError, call_command

from operations import admission
from sources import custody

from . import h2
from .conftest import call_bound, TEST_DRIVE_ACCOUNT, TEST_PROJECTS, app_dsn, migrator_dsn, set_data_class, super_dsn, super_sql
from .fixtures import add_member, make_user
from .mcp import call, cred_of
from .test_b03_membership import create_self, grant
from .test_h2_i2_custody import BUDGET

DRIVE = h2.MAIN.fake
RELEASE_ID = "20261201T120000Z-abc123"
ACCOUNT = TEST_DRIVE_ACCOUNT
PROJECTS = TEST_PROJECTS
PATHS = ["AI_DRIVE_CONNECTOR", "OPERATOR_COPY", "VERIFIER", "EXPORT_WRITER", "DATABASE_RETENTION", "INDEPENDENT_BACKUP",
         "DISCONNECTION_HANDLING", "AGENT_INTAKE"]
STATE = {}  # the drill of this module, used by the admission test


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


def bound_call(user, tool, cred_extra=None, **inp):
    cred = {**cred_of(user), "client_id": "claude-client", **(cred_extra or {})}  # the Worker's verified OAuth client
    return call_bound(binding(), tool, cred, inp)  # REV-024: with the Worker's grant proof


def data_class():
    return super_sql("SELECT data_class FROM tfai_instance WHERE id = 1")[0][0]


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_i5")
    # FU-35: "USER" is an Owner of the company like every member; "OUTSIDER" (no membership) is the refused actor
    u = {k: make_user(k, tmp) for k in ("OWNER", "USER", "OUTSIDER")}
    grant(u["OWNER"], "COMPANY_CREATE")
    a = create_self(u["OWNER"], "CO-I5 Admission Synthetic")
    add_member(a, u["USER"])
    return {"u": u, "A": a, "tmp": tmp}


@pytest.fixture()
def db():
    conn = psycopg.connect(migrator_dsn(), autocommit=True)
    yield custody.OperatorDB(conn)
    conn.close()


def decision(**paths):
    return {"paths": {p: paths.get(p, "PERMITTED") for p in PATHS}, "google_account": ACCOUNT,
            "cloud_project_ids": PROJECTS,
            "documents": [{"url": "https://workspace.google.com/terms/ai-tools/", "version": "2026-11-24",
                           "sha256": hashlib.sha256(b"synthetic text as read").hexdigest()}],
            "lifecycle": {"accounting_retention": "statutory period", "on_disconnection": "no deletion of ledger"},
            "note": "synthetic test decision"}


def decide(fx, tmp_path, **paths):
    f = tmp_path / f"decision-{secrets.token_hex(4)}.json"
    f.write_text(json.dumps(decision(**paths)))
    out = io.StringIO()
    call_command("tfai_compliance_decide", file=str(f), actor=fx["u"]["OWNER"].email, stdout=out)
    return int(out.getvalue().split("id=")[1].split()[0])


def reopen(fx, *paths, disconnected=False):
    call_command("tfai_compliance_reopen", path=list(paths), reason="synthetic material change",
                 connector_disconnected=disconnected, actor=fx["u"]["OWNER"].email, stdout=io.StringIO())


def place(cid, data, media="text/plain"):
    r = h2.roots(cid)
    inbox, copy = h2.fid("in"), h2.fid("cp")
    DRIVE.add_file(inbox, r["INBOX"]["folder_id"], data, media)
    DRIVE.add_file(copy, r["PROCESSED"]["folder_id"], data, media)
    return inbox, copy


# ---------------------------------------------------------------- §4.2 data-class gate
def test_no_new_evidence_in_an_ordinary_company_before_admission(fx):
    u, a = fx["u"], fx["A"]
    data = f"Synthetic before class change {uuid.uuid4().hex}\n".encode()
    pending = h2.candidate(u["USER"], a, "pending.txt")  # recorded while REAL
    set_data_class(super_dsn(), "SYNTHETIC")
    try:
        batch = str(uuid.uuid4())
        assert call(u["USER"], "source_batch_open", company_id=str(a), batch_id=batch)["ok"]
        r = call(u["USER"], "source_candidate", company_id=str(a), batch_id=batch, inbox_file_id=h2.fid("in"),
                 copy_file_id=h2.fid("cp"), name="real.csv", media_type="text/csv")
        assert r["code"] == "E-DATA-CLASS"
        payload = h2.commit_payload(a, pending, data, "text/plain", text=data.decode())
        assert h2.op_code("tfai_op_source_verify_commit", payload) == "E-DATA-CLASS"  # nor a verified source
        assert super_sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s",
                         [pending["source_id"]])[0][0] == "PENDING"
        with pytest.raises(psycopg.Error, match="E-DATA-CLASS"):  # the class changes only through admission
            super_sql("UPDATE tfai_instance SET data_class = 'REAL' WHERE id = 1")
        with pytest.raises(psycopg.Error, match="permission denied|E-DATA-CLASS"):
            op("UPDATE tfai_instance SET data_class = 'REAL' WHERE id = 1 RETURNING 1")
    finally:
        set_data_class(super_dsn(), "REAL")
    with pytest.raises(psycopg.Error, match="E-DATA-CLASS"):  # and never back
        super_sql("UPDATE tfai_instance SET data_class = 'SYNTHETIC' WHERE id = 1")
    assert data_class() == "REAL"


def test_the_schema_head_refuses_a_build_tested_against_an_older_head(fx):
    """I-5 raised the schema head to 2 and the REV-022 corrections to 3 (the Worker calls new functions and
    carries data_class): I-4 and I-5 builds are refused."""
    b = binding()
    # REV-024 set 4; WP-00 (FU-35) 5, WP-01 (FU-28) 6, WP-09a (FU-7) 7, WP-09a signed agent tools (FU-1) 8
    assert b["schema_head_min"] == 51
    for head in (1, 2, 3, 4, 5, 6, 7):
        old = {**b, "schema_head_min": head, "schema_head_max": head}
        assert call_bound(old, "company_list", cred_of(fx["u"]["OWNER"]))["code"] == "E-BINDING-MISMATCH"
    no_class = {k: v for k, v in b.items() if k != "data_class"}
    assert call_bound(no_class, "company_list", cred_of(fx["u"]["OWNER"]))["code"] == "E-BINDING-MISMATCH"


def full_drill(fx, db, tmp_path, n=1):
    """A complete synthetic drill on the current deployment (instance SYNTHETIC): create, verify, back up, lose the
    copies, observe the loss, recover from the backup, record. Returns the receipt id."""
    o = fx["u"]["OWNER"]
    out = io.StringIO()
    call_command("tfai_drill", "create", actor=o.email, stdout=out)
    cid = out.getvalue().split()[1]
    backup = tmp_path / f"drill-{secrets.token_hex(3)}"
    backup.mkdir()
    srcs = []
    for i in range(n):
        d = f"Synthetic drill {i} {uuid.uuid4().hex}\n".encode()
        inbox, copy = place(cid, d)
        out = io.StringIO()
        call_command("tfai_drill", "candidate", company=cid, name=f"d{i}.txt", media_type="text/plain",
                     inbox_file_id=inbox, copy_file_id=copy, stdout=out)
        sid, batch = (w.split("=")[1] for w in out.getvalue().split()[1:3])
        assert custody.verify_batch(db, DRIVE, batch, o.email, BUDGET)[0]["integrity"] == "VERIFIED"
        (backup / f"d{i}.txt").write_bytes(d)
        srcs.append((sid, copy, d, backup / f"d{i}.txt"))
    manifest = backup / "manifest.json"
    call_command("tfai_backup_manifest", company=cid, dir=str(backup), out=str(manifest), stdout=io.StringIO())
    call_command("tfai_backup_attest", company=cid, manifest=str(manifest), actor=o.email, stdout=io.StringIO())
    versions = h2.root_versions(cid)
    for sid, copy, d, f in srcs:
        DRIVE.trash(copy)
    h2.MAIN.sweep(cid)
    for sid, copy, d, f in srcs:
        good = DRIVE.add_file(h2.fid("rc"), h2.roots(cid)["PROCESSED"]["folder_id"], d, "text/plain")
        custody.recover(db, DRIVE, cid, sid, f, good, o.email, versions)
    out = io.StringIO()
    call_command("tfai_drill", "record", company=cid, actor=o.email, release_id=RELEASE_ID, stdout=out)
    return json.loads(out.getvalue().splitlines()[-1])["drill_receipt_id"]


# ---------------------------------------------------------------- §11.1 recovery drill
def test_the_recovery_drill_runs_in_a_fenced_company_and_its_receipt_is_fetched_not_typed(fx, db, tmp_path):
    o = fx["u"]["OWNER"]
    with pytest.raises(CommandError, match="E-AUTH-OWNER"):
        call_command("tfai_drill", "create", actor=fx["u"]["OUTSIDER"].email, stdout=io.StringIO())
    set_data_class(super_dsn(), "SYNTHETIC")  # the drill is what runs before admission
    try:
        # REV-022/023 H2I-B05: the drill starts on the recorded deployment of its release (the drill company is the
        # execution, bound to that deployment)
        call_command("tfai_deployment_record", release_record=str(release_record(tmp_path, "a" * 40)),
                     worker_version_id="synthetic-drill", stdout=io.StringIO())
        out = io.StringIO()
        call_command("tfai_drill", "create", actor=o.email, stdout=out)
        cid = out.getvalue().split()[1]
        assert out.getvalue().split()[2] == f"deployment={super_sql('SELECT max(id) FROM tfai_deployment')[0][0]}"
        assert super_sql("SELECT purpose FROM tfai_company WHERE id = %s", [cid])[0][0] == "RECOVERY_DRILL"
        data = [f"Synthetic drill {i} {uuid.uuid4().hex}\n".encode() for i in range(2)]
        sources = []
        for i, d in enumerate(data):
            inbox, copy = place(cid, d)
            out = io.StringIO()
            call_command("tfai_drill", "candidate", company=cid, name=f"drill{i}.txt", media_type="text/plain",
                         inbox_file_id=inbox, copy_file_id=copy, stdout=out)
            sid, batch = (w.split("=")[1] for w in out.getvalue().split()[1:3])
            res = custody.verify_batch(db, DRIVE, batch, o.email, BUDGET)
            assert [r["integrity"] for r in res] == ["VERIFIED"], res
            sources.append({"sid": sid, "copy": copy, "data": d})
        with pytest.raises(CommandError, match="E-DRILL-COMPANY"):  # an ordinary company is never a drill
            call_command("tfai_drill", "record", company=str(fx["A"]), actor=o.email, release_id=RELEASE_ID)
        with pytest.raises(CommandError, match="E-DRILL-DEPLOYMENT"):
            call_command("tfai_drill", "record", company=cid, actor=o.email, release_id="20261130T000000Z-000000")

        def record():
            out = io.StringIO()
            call_command("tfai_drill", "record", company=cid, actor=o.email, release_id=RELEASE_ID, stdout=out)
            return json.loads(out.getvalue().splitlines()[-1])

        with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE"):  # no backup yet
            record()
        backup = tmp_path / "drill-backup"
        backup.mkdir()
        for i, s in enumerate(sources):
            (backup / f"d{i}.txt").write_bytes(s["data"])
        manifest = tmp_path / "drill-manifest.json"
        call_command("tfai_backup_manifest", company=cid, dir=str(backup), out=str(manifest), stdout=io.StringIO())
        call_command("tfai_backup_attest", company=cid, manifest=str(manifest), actor=o.email, stdout=io.StringIO())
        with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE"):  # backed up but not recovered from it
            record()
        versions = h2.root_versions(cid)
        for i, s in enumerate(sources):
            DRIVE.trash(s["copy"])  # the drill loses the Drive copies
        h2.MAIN.sweep(cid)
        for i, s in enumerate(sources[:1]):
            good = DRIVE.add_file(h2.fid("rc"), h2.roots(cid)["PROCESSED"]["folder_id"], s["data"], "text/plain")
            custody.recover(db, DRIVE, cid, s["sid"], backup / f"d{i}.txt", good, o.email, versions)
        with pytest.raises(CommandError, match="E-DRILL-INCOMPLETE"):  # every drill source, not one
            record()
        s = sources[1]
        good = DRIVE.add_file(h2.fid("rc"), h2.roots(cid)["PROCESSED"]["folder_id"], s["data"], "text/plain")
        custody.recover(db, DRIVE, cid, s["sid"], backup / "d1.txt", good, o.email, versions)
        with pytest.raises(CommandError, match="E-AUTH-OWNER"):
            call_command("tfai_drill", "record", company=cid, actor=fx["u"]["OUTSIDER"].email, release_id=RELEASE_ID)
        res = record()
        rec = super_sql("SELECT procedure_version, release_id, expected_hashes, jsonb_array_length(recovery_binding_ids), "
                        "jsonb_array_length(loss_observation_ids), deployment_id "
                        "FROM tfai_drill_receipt WHERE id = %s", [res["drill_receipt_id"]])[0]
        assert rec[:2] == (admission.PROCEDURE_VERSION, RELEASE_ID) and rec[3] == 2 and rec[4] == 2
        assert rec[5] == super_sql("SELECT max(id) FROM tfai_deployment")[0][0]
        assert rec[2] == {s["sid"]: hashlib.sha256(s["data"]).hexdigest() for s in sources}
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            super_sql("UPDATE tfai_drill_receipt SET release_id = 'x' WHERE id = %s", [res["drill_receipt_id"]])
        STATE.update(drill_company=cid, drill_receipt_id=res["drill_receipt_id"])
    finally:
        set_data_class(super_dsn(), "REAL")


def test_the_drill_company_is_invisible_to_the_tools(fx):
    cid = STATE["drill_company"]
    o = fx["u"]["OWNER"]
    listed = {c["company_id"] for c in bound_call(o, "company_list")["companies"]}
    assert str(fx["A"]) in listed and cid not in listed
    for tool in ("source_list", "worklist"):
        assert bound_call(o, tool, company_id=cid)["code"] == "E-NOT-FOUND", tool


# ---------------------------------------------------------------- §11.2 compliance decision and reopen
def test_the_compliance_decision_names_every_path_account_project_and_document(fx, tmp_path):
    def refused(d, who=None):
        f = tmp_path / f"bad-{secrets.token_hex(3)}.json"
        f.write_text(json.dumps(d))
        with pytest.raises(CommandError) as e:
            call_command("tfai_compliance_decide", file=str(f), actor=who or fx["u"]["OWNER"].email)
        return str(e.value)

    good = decision()
    assert "E-AUTH-OWNER" in refused(good, fx["u"]["OUTSIDER"].email)
    for broken in ({**good, "paths": {k: v for k, v in good["paths"].items() if k != "EXPORT_WRITER"}},
                   {**good, "paths": {**good["paths"], "VERIFIER": "ACCEPTED_RISK"}},
                   {**good, "google_account": "not-an-email"}, {**good, "cloud_project_ids": []},
                   {**good, "documents": [{"url": "http://x", "version": "1", "sha256": "0" * 64}]},
                   {**good, "documents": [{"url": "https://x", "version": "1", "sha256": "abc"}]},
                   {**good, "lifecycle": {"accounting_retention": "x"}}):
        assert "E-COMPLIANCE-INPUT" in refused(broken)
    eid = decide(fx, tmp_path)
    assert op("SELECT tfai_op_compliance_check('{\"path\":\"VERIFIER\"}'::jsonb)")["status"] == "PERMITTED"
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        super_sql("UPDATE tfai_compliance_event SET paths = '{}' WHERE id = %s", [eid])


def test_a_reopened_path_refuses_at_the_start_and_in_the_commit(fx, db, tmp_path):
    o, a = fx["u"]["OWNER"], fx["A"]
    data = f"Synthetic reopen {uuid.uuid4().hex}\n".encode()
    cand = h2.candidate(fx["u"]["USER"], a, "reopen.txt")
    inbox, copy = place(a, data)
    try:
        reopen(fx, "VERIFIER")
        calls = len(DRIVE.calls)
        for run in (lambda: custody.verify_batch(db, DRIVE, cand["batch_id"], o.email, BUDGET),
                    lambda: custody.sweep(db, DRIVE, a),
                    lambda: custody.sweep(db, DRIVE, a, restore=True),  # the restore sweep after a restore
                    lambda: custody.recover(db, DRIVE, a, cand["source_id"], tmp_path / "none", copy, o.email, {}),
                    lambda: custody.register_root(db, DRIVE, a, "INBOX", h2.fid("in"), o.email)):
            with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-REOPENED"):
                run()
        assert len(DRIVE.calls) == calls  # refused before any Google access
        # the commit transaction refuses too (a reopen between the start check and the commit)
        payload = h2.commit_payload(a, cand, data, "text/plain", text=data.decode())
        assert h2.op_code("tfai_op_source_verify_commit", payload) == "E-COMPLIANCE-REOPENED"
        assert h2.op_code("tfai_op_sweep_start", {"company_id": str(a), "mode": "ROUTINE"}) == "E-COMPLIANCE-REOPENED"
        with pytest.raises(psycopg.Error, match="E-COMPLIANCE-REOPENED"):
            h2.register_root(a, "INBOX")
        decide(fx, tmp_path, EXPORT_WRITER="PROHIBITED")  # a prohibited path refuses like a reopened one
        with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-PATH"):
            custody.export_root_init(db, DRIVE, None, a, o.email)
        with pytest.raises(psycopg.Error, match="E-COMPLIANCE-PATH"):
            h2.register_root(a, "EXPORTS")
        reopen(fx, "INDEPENDENT_BACKUP")
        manifest = tmp_path / "m.json"
        manifest.write_text(json.dumps({"company_id": str(a), "entries": []}))
        with pytest.raises(CommandError, match="E-COMPLIANCE-REOPENED"):
            call_command("tfai_backup_attest", company=str(a), manifest=str(manifest), actor=o.email)
        decide(fx, tmp_path, OPERATOR_COPY="NOT_USED")  # DEV-06H H-02: the assistant's connector is the only copy path
        with pytest.raises(CommandError, match="E-COMPLIANCE-CONNECTOR"):  # disconnect it in the assistant first
            reopen(fx, "AI_DRIVE_CONNECTOR")
        reopen(fx, "AI_DRIVE_CONNECTOR", disconnected=True)
        batch = str(uuid.uuid4())
        assert call(fx["u"]["USER"], "source_batch_open", company_id=str(a), batch_id=batch)["ok"]
        r = call(fx["u"]["USER"], "source_candidate", company_id=str(a), batch_id=batch, inbox_file_id=h2.fid("in"),
                 copy_file_id=h2.fid("cp"), name="after.csv", media_type="text/csv")
        assert r["code"] == "E-COMPLIANCE-REOPENED"  # real-data imports refuse while the connector path is reopened
        assert super_sql("SELECT connector_disconnected_confirmed FROM tfai_compliance_event ORDER BY id DESC LIMIT 1")[0][0]
        # DEV-06H H-02: with the Operator copy path PERMITTED, an assistant without a Drive connector still imports
        decide(fx, tmp_path, AI_DRIVE_CONNECTOR="NOT_USED")
        r = call(fx["u"]["USER"], "source_candidate", company_id=str(a), batch_id=batch, inbox_file_id=h2.fid("in"),
                 copy_file_id=h2.fid("cp"), name="after.csv", media_type="text/csv")
        assert r["ok"], r
    finally:
        decide(fx, tmp_path)
    assert custody.verify_batch(db, DRIVE, cand["batch_id"], o.email, BUDGET)[0]["integrity"] == "VERIFIED"


# ---------------------------------------------------------------- §11.3 deployment record
def release_record(tmp_path, tested_commit, **over):
    rec = {"release_id": RELEASE_ID, "tested_commit": tested_commit,
           "contract": {"tool_catalogue_digest": binding()["contract_digest"]},
           "worker_release": {"src_sha256": hashlib.sha256(b"synthetic worker src").hexdigest()}}
    rec.update(over)
    f = tmp_path / f"release-{secrets.token_hex(3)}.json"
    f.write_text(json.dumps(rec))
    return f


def test_the_deployment_record_must_match_the_live_contract(tmp_path):
    with pytest.raises(CommandError, match="E-DEPLOYMENT-INPUT"):
        call_command("tfai_deployment_record", release_record=str(release_record(tmp_path, "a" * 40, contract=None)),
                     worker_version_id="v1")
    other = release_record(tmp_path, "a" * 40, contract={"tool_catalogue_digest": "0" * 64})
    with pytest.raises(CommandError, match="E-DEPLOYMENT-CONTRACT"):
        call_command("tfai_deployment_record", release_record=str(other), worker_version_id="v1")
    out = io.StringIO()
    call_command("tfai_deployment_record", release_record=str(release_record(tmp_path, "a" * 40)),
                 worker_version_id="synthetic-v1", stdout=out)
    assert out.getvalue().startswith("DEPLOYMENT_RECORDED id=")


# ---------------------------------------------------------------- §11.3 admission and H2R6-N03
REPO = "walter-luo/taxfinanceai"


class FakeGitHub:
    def __init__(self):
        self.comments = {}

    def add(self, cid, body, pr=10, author="independent-reviewer"):
        self.comments[cid] = {"id": cid, "body": body, "author": author,
                              "html_url": f"https://github.com/{REPO}/pull/{pr}#issuecomment-{cid}"}

    def comment(self, repository, comment_id):
        c = self.comments.get(int(comment_id))
        if repository != REPO or c is None:
            raise admission.AdmissionRefused(f"comment {comment_id} not readable (HTTP 404)")
        return dict(c)


def gitc(repo, *args):
    return subprocess.run(["git", "-C", str(repo), "-c", "user.email=builder@synthetic.invalid", "-c", "user.name=builder",
                           *args], check=True, capture_output=True, text=True).stdout.strip()


def commit_files(repo, files, msg):
    for path, text in files.items():
        p = repo / path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    gitc(repo, "add", "-A")
    gitc(repo, "commit", "-q", "-m", msg)
    return gitc(repo, "rev-parse", "HEAD")


PRE_ID, D16_ID = "TFAI-REV-SYN-001", "TFAI-REV-SYN-002"


def pre_text(extra=""):
    return (f"# {PRE_ID}\n\n| Field | Value |\n|---|---|\n| Commit reviewed | 1111111 |\n\n| Finding | Disposition |\n"
            f"|---|---|\n| H2-B01 | CLOSED — synthetic |\n| H2-B06 | OPEN |\n{extra}")


def record_text(reviewed, extra=""):
    return (f"REVIEW-RECORD {D16_ID}\n\n| Field | Value |\n|---|---|\n| Commit reviewed | `{reviewed}` |\n"
            f"| Verdict | APPROVE |\n\n"
            f"| Finding | Disposition |\n|---|---|\n| H2-B02 | CLOSED |\n| H2-B01 | NOT REOPENED |\n{extra}")


def stored(text):
    return f"<!-- Stored per D-16 from the PR comment; body sha256: {admission.sha256(text)} -->\n{text}"


@pytest.fixture()
def reviews(tmp_path):
    """A synthetic repository: a pinned pre-D-16 record, the implementation commit, then only successor paths
    (the stored D-16 copy and evidence). The fake GitHub holds the D-16 request and record comments."""
    repo = tmp_path / "repo"
    repo.mkdir()
    gitc(repo, "init", "-q")
    # D-15: the four mandatory records (synthetic stand-ins with the real ids), each closing its own blocker
    mandatory = {f"docs/reviews/{rid}.md": f"# {rid}\n\n| {rid[-3:]}X-B01 | CLOSED |\n" for rid in admission.MANDATORY_RECORDS}
    c0 = commit_files(repo, {f"docs/reviews/{PRE_ID}.md": pre_text(), **mandatory}, "pre-D-16 records")
    c1 = commit_files(repo, {"src/app.py": "print('synthetic')\n"}, "implementation")
    body = record_text(c1)
    c2 = commit_files(repo, {f"docs/reviews/independent/{D16_ID}.md": stored(body), "evidence/run.log": "synthetic\n"},
                      "evidence and stored record")
    gh = FakeGitHub()
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\n**Commit to review:** `{c1[:7]}` on PR #10.\n")  # abbreviated, as posted
    gh.add(102, body)
    lst = {"records": [{"id": PRE_ID, "kind": "PRE_D16", "path": f"docs/reviews/{PRE_ID}.md", "commit": c0,
                        "provenance_confirmed": True}]
                      + [{"id": rid, "kind": "PRE_D16", "path": f"docs/reviews/{rid}.md", "commit": c0,
                          "provenance_confirmed": True} for rid in admission.MANDATORY_RECORDS]
                      + [{"id": D16_ID, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": 101,
                        "record_comment_id": 102, "provenance_confirmed": True, "implementation_review": True}],
           "findings": ["H2-B01", "H2-B02", "H2-B06"]}
    return {"repo": repo, "c0": c0, "c1": c1, "c2": c2, "gh": gh, "list": lst, "tmp": tmp_path}


def bundle(rv, lst=None, tested=None, gh=None, state=None, release=None):
    path = rv["tmp"] / f"list-{secrets.token_hex(3)}.json"
    path.write_text(json.dumps(lst or rv["list"]))
    rel = release or release_record(rv["tmp"], tested or rv["c2"])
    return admission.build_bundle(rv["repo"], path, rel, state or op("SELECT tfai_op_admission_state()"),
                                  gh or rv["gh"], ACCOUNT, PROJECTS)


def refusal(rv, **kw):
    with pytest.raises(admission.AdmissionRefused) as e:
        bundle(rv, **kw)
    return str(e.value)


def test_the_independent_closure_check_reconciles_the_required_findings(fx, reviews, tmp_path):
    """H2R6-N03: records fetched (pinned file before D-16; PR comments after), linkage checked, latest dispositions
    reconciled, unreviewed changes refused. Pure checks: the state is a valid synthetic admission state."""
    rv = reviews
    call_command("tfai_deployment_record", release_record=str(release_record(tmp_path, rv["c2"])),
                 worker_version_id="synthetic-v2", stdout=io.StringIO())
    decide(fx, tmp_path)
    state = op("SELECT tfai_op_admission_state()")
    state["instance"]["data_class"] = "SYNTHETIC"  # the admission precondition, without changing the database
    state["drill_receipt"]["deployment_id"] = state["deployment"]["id"]  # as if the drill ran on this deployment
    b, b_sha, list_sha = bundle(rv, state=state)
    assert b["findings"] == {"H2-B01": "CLOSED", "H2-B02": "CLOSED", "H2-B06": "EXEMPT",
                             **{f"{r[-3:]}X-B01": "CLOSED" for r in admission.MANDATORY_RECORDS}}
    assert [r["id"] for r in b["records"]] == [PRE_ID, *admission.MANDATORY_RECORDS, D16_ID]
    assert b["records"][-1]["reviewed_commit"] == rv["c1"]
    assert b_sha == admission.sha256(admission.canonical(b)) and len(list_sha) == 64

    def changed(**edit):
        lst = json.loads(json.dumps(rv["list"]))
        for k, v in edit.items():
            lst["records"][-1 if k.startswith("d16_") else 0][k.split("_", 1)[1]] = v
        return lst

    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    del gh.comments[102]
    assert "not readable" in refusal(rv, gh=gh, state=state)  # a missing record
    assert "H2-B09: latest disposition MISSING" in refusal(rv, lst={**rv["list"], "findings": ["H2-B09"]}, state=state)
    assert "record comment is not on walter-luo/taxfinanceai PR #11" in refusal(rv, lst=changed(d16_pr=11), state=state)
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\nPlease review {rv['c1']}.\n")  # mentioned, but not designated
    assert "does not designate the record's reviewed commit" in refusal(rv, gh=gh, state=state)
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\n**Commit to review:** `{rv['c0'][:7]}`\n")  # another commit
    assert "designates another commit than the record reviewed" in refusal(rv, gh=gh, state=state)
    gh.add(101, f"REVIEW-REQUEST {D16_ID}\nPlease review commit {rv['c1']}.\n", pr=9)
    assert "request comment is not on" in refusal(rv, gh=gh, state=state)
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    gh.add(102, record_text(rv["c1"], "| H2-B02 | OPEN |\n"))
    msg = refusal(rv, gh=gh, state=state)
    assert "conflicting dispositions for H2-B02" in msg and "differs from the stored copy" in msg
    assert "has not confirmed" in refusal(rv, lst=changed(d16_provenance_confirmed=False), state=state)
    assert "does not start with its record id" in refusal(rv, lst=changed(pre_path=f"docs/reviews/{PRE_ID}.md",
                                                                          pre_commit=rv["c1"], pre_id="TFAI-REV-SYN-009"),
                                                          state=state)
    assert "duplicate record id" in refusal(rv, lst={**rv["list"], "records": rv["list"]["records"] * 2}, state=state)
    later = commit_files(rv["repo"], {"src/app.py": "print('changed after review')\n"}, "unreviewed change")
    assert "unreviewed change after" in refusal(rv, tested=later, state=state)
    gitc(rv["repo"], "reset", "-q", "--hard", rv["c2"])
    # a reopened finding in a later record is open again; a later NOT REOPENED keeps the earlier closure
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    body = record_text(rv["c1"]).replace("| H2-B01 | NOT REOPENED |", "| H2-B01 | REOPENED — synthetic |")
    gh.add(102, body)
    assert "H2-B01: latest disposition OPEN" in refusal(rv, gh=gh, state=state)
    # the evidence state: compliance, drill and deployment must match the release
    bad = json.loads(json.dumps(state))
    bad["compliance"]["paths"]["EXPORT_WRITER"] = "UNRESOLVED"
    assert "EXPORT_WRITER: UNRESOLVED" in refusal(rv, state=bad)
    bad = json.loads(json.dumps(state))
    bad["drill_receipt"]["release_id"] = "20261130T000000Z-000000"
    assert "drill receipt does not match" in refusal(rv, state=bad)
    bad = json.loads(json.dumps(state))
    bad["backup_attestation"]["latest_of_company"] = False
    assert "no longer the latest of the drill company" in refusal(rv, state=bad)
    assert "not the release record given" in refusal(rv, release=release_record(tmp_path, rv["c1"]), state=state)


REAL_D16 = ((19, 7297870924, 7298047161), (20, 7298106779, 7298223583), (21, 7298263455, 7298370050),
            (22, 7311560628, 7311805834), (23, 7316885221, 7318321138), (24, 7320870978, 7321451450),
            (25, 7323069979, 7324114470), (26, 7398043114, 7398279661),
            (27, 7398730316, 7398856147),
            (28, 7399587322, 7399684101))


def real_request(n):
    """The real REVIEW-REQUEST comment body of record n (a ChatGPT record number, or a full record id such as the
    DEV-06H builder self-review TFAI-MVP-REV-BUILDER-001), stored verbatim with its D-16 header in tests/data or, from
    REV-031 on, in docs/reviews/requests (a successor path: storing a request after the final review changes no code)."""
    name = f"{n}.request.md" if isinstance(n, str) else f"TFAI-MVP-REV-CHATGPT-0{n}.request.md"
    base = Path(settings.BASE_DIR)
    path = base / "tests/data/review_requests" / name
    raw = (path if path.exists() else base / "docs/reviews/requests" / name).read_bytes()
    header, body = raw.split(b"\n", 1)
    assert admission.sha256(body) in header.decode()
    return body.decode("utf-8")


def real_reviews(last):
    """The required-review list and a fake GitHub serving the real request and record comments of PR #10, up to record
    ``last`` (the implementation review), with the records read from their stored D-16 copies."""
    root = settings.BASE_DIR
    store = subprocess.run(["git", "-C", str(root), "log", "--diff-filter=A", "--format=%H", "--",
                            f"docs/reviews/independent/TFAI-MVP-REV-CHATGPT-0{last}.md"], check=True,
                           capture_output=True, text=True).stdout.split()[-1]
    gh = FakeGitHub()
    lst = {"records": [{"id": f"TFAI-MVP-REV-CHATGPT-0{n}", "kind": "PRE_D16", "provenance_confirmed": True,
                        "path": f"docs/reviews/independent/TFAI-MVP-REV-CHATGPT-0{n}.md", "commit": store}
                       for n in (12, 17, 18)],
           "findings": ["H2-B01", "H2-B06", "H2-B11", "H2R3-B05", "H2R4-B04", "H2R5-B01"]}
    for n, req_id, rec_id in REAL_D16:
        if n > last:
            break
        rid = f"TFAI-MVP-REV-CHATGPT-0{n}"
        _, body = admission.stored_body(root, store, rid)
        gh.add(rec_id, body)
        gh.add(req_id, real_request(n))
        lst["records"].append({"id": rid, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": req_id,
                               "record_comment_id": rec_id, "provenance_confirmed": True,
                               "implementation_review": n == last})
    return root, store, lst, gh


def test_the_check_reads_the_stored_independent_records_of_this_repository():
    """The parser and linkage checks on the real H-2 records (REV-012, REV-017 and REV-018 pinned files; REV-019 to
    REV-021 from their stored D-16 copies and the real request comments, served by a fake GitHub with the comment ids
    of PR #10). Offline. Every check passes except D-15: REV-014, REV-015 and REV-016 do not exist yet."""
    root, store, lst, gh = real_reviews(21)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    assert str(e.value).split("; ") == [f"TFAI-MVP-REV-CHATGPT-0{n}: required by D-15 but missing from the "
                                        "required-review list" for n in (14, 15, 16)]


def test_real_data_admission_is_one_owner_typed_transaction_on_a_current_bundle(fx, db, reviews, tmp_path, monkeypatch):
    rv, o = reviews, fx["u"]["OWNER"]
    rel = release_record(tmp_path, rv["c2"])
    call_command("tfai_deployment_record", release_record=str(rel), worker_version_id="synthetic-v3", stdout=io.StringIO())
    decide(fx, tmp_path)
    lst = tmp_path / "REQUIRED_REVIEWS.json"
    lst.write_text(json.dumps(rv["list"]))
    for var, pid in (("TFAI_DRIVE_CLIENT_FILE", PROJECTS[0]), ("TFAI_DRIVE_WRITER_CLIENT_FILE", PROJECTS[1])):
        f = tmp_path / f"{var}.json"
        f.write_text(json.dumps({"installed": {"project_id": pid, "client_id": "synthetic"}}))
        monkeypatch.setenv(var, str(f))
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", ACCOUNT)
    monkeypatch.setattr(settings, "BASE_DIR", rv["repo"])
    monkeypatch.setattr("operations.management.commands.tfai_real_data_admit.Command.github", lambda self: rv["gh"])

    def admit(**kw):
        out = io.StringIO()
        call_command("tfai_real_data_admit", release_record=str(rel), review_list=str(lst), actor=o.email, stdout=out,
                     **kw)
        return out.getvalue().splitlines()

    with pytest.raises(CommandError, match="the instance is not SYNTHETIC"):
        admit()
    set_data_class(super_dsn(), "SYNTHETIC")
    try:
        full_drill(fx, db, tmp_path)  # on this deployment (REV-022 H2I-B05)
        lines = admit()
        assert lines[0] == "ADMISSION_READY"
        ready = json.loads(lines[1])
        uid = binding()["instance_uid"]
        assert ready["type"] == f"ADMIT REAL DATA {uid} {ready['bundle_sha256']}"
        with pytest.raises(CommandError, match="E-ADMIT-AUTHORIZATION"):  # the Owner approves the review list
            admit(authorization=ready["type"], approve_review_list="0" * 64)
        with pytest.raises(CommandError, match="E-ADMIT-AUTHORIZATION"):  # the exact phrase
            admit(authorization=f"ADMIT REAL DATA {uid} {'0' * 64}", approve_review_list=ready["review_list_sha256"])
        with pytest.raises(CommandError, match="E-AUTH-OWNER"):
            call_command("tfai_real_data_admit", release_record=str(rel), review_list=str(lst),
                         actor=fx["u"]["OUTSIDER"].email, authorization=ready["type"],
                         approve_review_list=ready["review_list_sha256"])
        # a bundle that is no longer current: the database re-checks every version it names
        state = op("SELECT tfai_op_admission_state()")
        payload = {"owner_email": o.email, "authorization": ready["type"], "bundle_sha256": ready["bundle_sha256"],
                   "review_list_sha256": ready["review_list_sha256"], "release_id": RELEASE_ID,
                   "deployment_id": state["deployment"]["id"], "deploy_epoch": state["instance"]["deploy_epoch"],
                   "drill_receipt_id": state["drill_receipt"]["id"], "compliance_event_id": state["compliance"]["id"],
                   "backup_attestation_id": state["backup_attestation"]["id"]}
        reopen(fx, "DATABASE_RETENTION")
        assert h2.op_code("tfai_op_admit", payload) == "E-ADMIT-STALE"
        with pytest.raises(CommandError, match="not a decision"):  # and the command refuses a reopened record
            admit()
        decide(fx, tmp_path, DATABASE_RETENTION="UNRESOLVED")
        with pytest.raises(CommandError, match="DATABASE_RETENTION: UNRESOLVED"):  # UNRESOLVED is never admitted
            admit()
        payload["compliance_event_id"] = op("SELECT max(id) FROM tfai_compliance_event")
        assert h2.op_code("tfai_op_admit", payload) == "E-ADMIT-COMPLIANCE"
        decide(fx, tmp_path)
        call_command("tfai_deployment_record", release_record=str(rel), worker_version_id="synthetic-v4",
                     stdout=io.StringIO())
        payload["compliance_event_id"] = op("SELECT max(id) FROM tfai_compliance_event")
        assert h2.op_code("tfai_op_admit", payload) == "E-ADMIT-STALE"  # another deployment since
        with pytest.raises(CommandError, match="drill receipt does not match the current deployment"):
            admit()  # the drill ran on the previous deployment
        receipt = full_drill(fx, db, tmp_path)
        ready = json.loads(admit()[1])
        assert data_class() == "SYNTHETIC"
        lines = admit(authorization=ready["type"], approve_review_list=ready["review_list_sha256"])
        assert lines[0] == "REAL_DATA_ADMITTED" and json.loads(lines[1])["data_class"] == "REAL"
        assert data_class() == "REAL"
        row = super_sql("SELECT bundle_sha256, review_list_sha256, release_id, drill_receipt_id::text "
                        "FROM tfai_admission ORDER BY admitted_at DESC LIMIT 1")[0]
        assert row == (ready["bundle_sha256"], ready["review_list_sha256"], RELEASE_ID, receipt)
        assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'REAL_DATA_ADMITTED'")[0][0] >= 1
        with pytest.raises(CommandError, match="E-ADMIT-STATE|not SYNTHETIC"):
            admit(authorization=ready["type"], approve_review_list=ready["review_list_sha256"])
        with pytest.raises(psycopg.Error, match="E-DATA-CLASS"):
            super_sql("UPDATE tfai_instance SET data_class = 'SYNTHETIC' WHERE id = 1")
    finally:
        set_data_class(super_dsn(), "REAL")


# ---------------------------------------------------------------- §13 call channel and web sessions
def test_every_bound_write_records_its_channel_and_client(fx):
    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT coalesce(max(id), 0) FROM tfai_audit_event")[0][0]
    assert bound_call(u["USER"], "source_batch_open", {"channel": "APP", "client_id": "web-app"}, company_id=str(a),
                      batch_id=str(uuid.uuid4()))["ok"]
    # REV-023 H2I-B07: a malformed client id is refused, never rewritten
    assert bound_call(u["USER"], "source_batch_open", {"client_id": "dcr-client<script>"}, company_id=str(a),
                      batch_id=str(uuid.uuid4()))["code"] == "E-CHANNEL"
    assert bound_call(u["USER"], "company_list", {"channel": "APP"})["ok"]  # a read records no channel event
    assert bound_call(u["USER"], "source_batch_open", {"channel": "APP"}, company_id=str(uuid.uuid4()),
                      batch_id=str(uuid.uuid4()))["code"] == "E-NOT-FOUND"
    rows = super_sql("SELECT detail->>'channel', detail->>'client_id', subject_ref FROM tfai_audit_event "
                     "WHERE action = 'CALL_CHANNEL' AND id > %s ORDER BY id", [before])
    # REV-022 H2I-B07: the bound (MCP) path cannot claim APP; APP comes only from tfai_web_call with a live session
    assert rows == [("MCP", "web-app", "tool:source_batch_open")]


def web(fn, *args):
    return app(f"SELECT {fn}(%s::jsonb{', %s' * len(args)})", json.dumps(binding()), *args)


def sha(s):
    return hashlib.sha256(s.encode()).hexdigest()


def test_web_sign_in_state_is_single_use_and_sessions_end(fx):
    nonce, verifier = secrets.token_urlsafe(16), secrets.token_urlsafe(32)
    state, browser = sha(secrets.token_hex(8)), sha(secrets.token_hex(8))
    assert web("tfai_web_login_begin", "not-a-hash", browser, nonce, verifier)["code"] == "E-INPUT"
    assert web("tfai_web_login_begin", state, browser, nonce, verifier)["ok"]
    assert web("tfai_web_login_take", state, browser) == {"ok": True, "nonce": nonce, "verifier": verifier}
    assert web("tfai_web_login_take", state, browser)["code"] == "E-WEB-STATE"  # single use
    old = sha(secrets.token_hex(8))
    super_sql("INSERT INTO tfai_web_login (state_sha256, browser_sha256, nonce, code_verifier, created_at) "
              "VALUES (%s, %s, 'n', 'v', now() - interval '11 minutes')", [old, browser])
    assert web("tfai_web_login_take", old, browser)["code"] == "E-WEB-STATE"  # older than 10 minutes
    with pytest.raises(psycopg.Error, match="permission denied"):  # the runtime reaches sessions only through functions
        app("SELECT count(*) FROM tfai_web_session")
    assert web("tfai_web_session_open", sha("google-unbound"), sha("t0"), sha("c0"))["code"] == "E-SIGNIN-UNBOUND"
    sub = f"google-web-{secrets.token_hex(6)}"
    op("SELECT tfai_op_identity_bind(%s::jsonb)",
       json.dumps({"email": fx["u"]["OWNER"].email, "subject_sha256": sha(sub), "bound_by": "operator"}))
    tokens = [secrets.token_hex(16) for _ in range(3)]
    for t in tokens:
        assert web("tfai_web_session_open", sha(sub), sha(t), sha("csrf" + t))["ok"]
    s = web("tfai_web_session_get", sha(tokens[0]))
    assert (s["ok"], s["user_id"], s["csrf_sha256"]) == (True, str(fx["u"]["OWNER"].pk), sha("csrf" + tokens[0]))
    assert web("tfai_web_session_get", sha("unknown"))["code"] == "E-WEB-SESSION"
    web("tfai_web_session_close", sha(tokens[0]))
    assert web("tfai_web_session_get", sha(tokens[0]))["code"] == "E-WEB-SESSION"  # signed out
    super_sql("UPDATE tfai_web_session SET expires_at = now() - interval '1 second' WHERE token_sha256 = %s",
              [sha(tokens[1])])
    assert web("tfai_web_session_get", sha(tokens[1]))["code"] == "E-WEB-SESSION"  # 8 hours, then expired
    wrong = {**binding(), "deploy_epoch": binding()["deploy_epoch"] + 1}
    assert app("SELECT tfai_web_session_get(%s::jsonb, %s)", json.dumps(wrong), sha(tokens[2]))["code"] == \
        "E-BINDING-MISMATCH"
    STATE["live_token"] = tokens[2]


def test_a_new_deployment_epoch_ends_every_web_session(fx):
    """Last in this module: it changes the binding."""
    t = STATE["live_token"]
    assert web("tfai_web_session_get", sha(t))["ok"]
    call_command("tfai_maintenance", on=True)
    try:
        call_command("tfai_epoch_bump", stdout=io.StringIO())
    finally:
        call_command("tfai_maintenance", off=True)
    assert web("tfai_web_session_get", sha(t))["code"] == "E-WEB-SESSION"


# ---------------------------------------------------------------- DEV-06H H-03: phase-1 waiver (P1)
def test_the_phase1_waiver_replaces_the_drill_only_when_typed_once_by_the_owner_and_named(fx, reviews, tmp_path,
                                                                                          monkeypatch):
    rv, o = reviews, fx["u"]["OWNER"]
    rel = release_record(tmp_path, rv["c2"])
    lst = tmp_path / "REQUIRED_REVIEWS.json"
    lst.write_text(json.dumps(rv["list"]))
    for var, pid in (("TFAI_DRIVE_CLIENT_FILE", PROJECTS[0]), ("TFAI_DRIVE_WRITER_CLIENT_FILE", PROJECTS[1])):
        f = tmp_path / f"{var}.json"
        f.write_text(json.dumps({"installed": {"project_id": pid, "client_id": "synthetic"}}))
        monkeypatch.setenv(var, str(f))
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", ACCOUNT)
    monkeypatch.setattr(settings, "BASE_DIR", rv["repo"])
    monkeypatch.setattr("operations.management.commands.tfai_real_data_admit.Command.github", lambda self: rv["gh"])

    def admit(**kw):
        out = io.StringIO()
        call_command("tfai_real_data_admit", release_record=str(rel), review_list=str(lst), actor=o.email, stdout=out,
                     **kw)
        return out.getvalue().splitlines()

    def waive(actor=None, **kw):
        out = io.StringIO()
        call_command("tfai_phase1_waiver", reason=kw.pop("reason", "Owner decision DEV-06H 19:40"),
                     actor=actor or o.email, stdout=out, **kw)
        return out.getvalue().splitlines()

    set_data_class(super_dsn(), "SYNTHETIC")
    try:
        # a new deployment: no drill on it, so without the waiver the admission is not ready
        call_command("tfai_deployment_record", release_record=str(rel), worker_version_id="synthetic-p1",
                     stdout=io.StringIO())
        decide(fx, tmp_path, AI_DRIVE_CONNECTOR="NOT_USED")  # a ChatGPT-only configuration (H-02)
        with pytest.raises(CommandError, match="drill"):
            admit()
        uid = binding()["instance_uid"]
        ready = waive()
        assert ready[0] == "PHASE1_WAIVER_READY"
        assert json.loads(ready[1]) == {"decision": "TFAI-DEC-MVP-DEV-06H", "type": f"WAIVE RECOVERY DRILL {uid}"}
        with pytest.raises(CommandError, match="E-WAIVER-AUTHORIZATION"):
            waive(authorization=f"WAIVE RECOVERY DRILL {uuid.uuid4()}")
        with pytest.raises(CommandError, match="E-AUTH-OWNER"):
            waive(actor=fx["u"]["OUTSIDER"].email, authorization=f"WAIVE RECOVERY DRILL {uid}")
        with pytest.raises(CommandError, match="E-WAIVER-INPUT"):
            waive(reason="   ", authorization=f"WAIVE RECOVERY DRILL {uid}")
        assert h2.op_code("tfai_op_phase1_waive", {"owner_email": o.email, "decision_ref": "TFAI-DEC-OTHER",
                                                    "reason": "x", "authorization": f"WAIVE RECOVERY DRILL {uid}"}) \
            == "E-WAIVER-INPUT"
        line = waive(authorization=f"WAIVE RECOVERY DRILL {uid}")[0]
        assert line.startswith("PHASE1_WAIVER_RECORDED id=")
        wid = line.split("id=")[1]
        with pytest.raises(CommandError, match="E-WAIVER-STATE"):  # once per instance
            waive(authorization=f"WAIVE RECOVERY DRILL {uid}")
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            super_sql("UPDATE tfai_phase1_waiver SET reason = 'changed' WHERE id = %s", [wid])
        assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'PHASE1_WAIVER_RECORDED' "
                         "AND subject_ref = %s", [f"phase1_waiver:{wid}"])[0][0] == 1
        lines = admit()
        assert lines[0] == "ADMISSION_READY"
        ready = json.loads(lines[1])
        # an admission that does not name the recorded waiver is stale (the bundle the Owner approved names it)
        state = op("SELECT tfai_op_admission_state()")
        assert state["phase1_waiver"]["id"] == wid
        payload = {"owner_email": o.email, "authorization": ready["type"], "bundle_sha256": ready["bundle_sha256"],
                   "review_list_sha256": ready["review_list_sha256"], "release_id": RELEASE_ID,
                   "deployment_id": state["deployment"]["id"], "deploy_epoch": state["instance"]["deploy_epoch"],
                   "compliance_event_id": state["compliance"]["id"]}
        assert h2.op_code("tfai_op_admit", payload) == "E-ADMIT-STALE"
        assert h2.op_code("tfai_op_admit", {**payload, "phase1_waiver_id": str(uuid.uuid4())}) == "E-ADMIT-STALE"
        decide(fx, tmp_path, AI_DRIVE_CONNECTOR="NOT_USED", OPERATOR_COPY="UNRESOLVED")  # compliance still decides
        with pytest.raises(CommandError, match="OPERATOR_COPY: UNRESOLVED"):
            admit()
        decide(fx, tmp_path, AI_DRIVE_CONNECTOR="NOT_USED")
        ready = json.loads(admit()[1])
        lines = admit(authorization=ready["type"], approve_review_list=ready["review_list_sha256"])
        assert lines[0] == "REAL_DATA_ADMITTED" and data_class() == "REAL"
        row = super_sql("SELECT phase1_waiver_id::text, drill_receipt_id, backup_attestation_id FROM tfai_admission "
                        "ORDER BY admitted_at DESC LIMIT 1")[0]
        assert row == (wid, None, None)
        with pytest.raises(psycopg.Error, match="tfai_admission_drill_or_waiver"):  # neither drill nor waiver
            super_sql("INSERT INTO tfai_admission (instance_uid, bundle_sha256, review_list_sha256, release_id, "
                      "deployment_id, compliance_event_id, deploy_epoch, contract_digest, admitted_by_id) "
                      "SELECT instance_uid, bundle_sha256, review_list_sha256, release_id, deployment_id, "
                      "compliance_event_id, deploy_epoch, contract_digest, admitted_by_id FROM tfai_admission "
                      "WHERE phase1_waiver_id = %s", [wid])
        with pytest.raises(CommandError, match="E-WAIVER-STATE"):  # after the admission
            waive(authorization=f"WAIVE RECOVERY DRILL {uid}")
    finally:
        # test databases only: remove the waiver and its admission so other tests see a drill-only instance
        with psycopg.connect(super_dsn(), autocommit=True) as conn:
            with conn.transaction():
                conn.execute("SET LOCAL session_replication_role = replica")
                conn.execute("DELETE FROM tfai_admission WHERE phase1_waiver_id IS NOT NULL")
                conn.execute("DELETE FROM tfai_phase1_waiver")
        decide(fx, tmp_path)
        set_data_class(super_dsn(), "REAL")
