"""REV-023 corrections (TFAI-MVP-REV-CHATGPT-023): regression cases for H2I-B02 to H2I-B08 and H2J-B01, each
traced with ``@finding`` (advice H2J-N01: the lock-order inventory is checked in tests/test_lock_order.py).

The concurrency cases are deterministic: each one holds a real lock (or blocks a real Drive call) in one
connection, starts the full affected operation in another thread, waits until PostgreSQL reports that operation
waiting on a lock (pg_stat_activity), changes the state, then releases. No case uses a sleep as evidence.
Synthetic data only."""
import io
import json
import secrets
import threading
import time
import uuid

import psycopg
import pytest
from django.core.management import CommandError, call_command

from operations import admission
from sources import custody
from sources.management import _custody_cli as cli

from . import h2
from . import test_h2_i3_export as i3
from . import test_h2_i5_admission as i5
from . import test_h2_r22_corrections as r22
from .conftest import call_bound, TEST_DRIVE_ACCOUNT, app_dsn, migrator_dsn, super_dsn, super_sql
from .fake_drive import FakeWriter
from .mcp import call, cred_of, ok, settle
from .test_b05_banking import BANK_MAP
from .test_b06_proposals import event
from .test_h2_i5_admission import REPO, FakeGitHub, release_record
from .test_h2_r22_corrections import (app, attest, binding, channels, decide, drill_setup, last_audit, maintenance,
                                      op, recover_all, record_drill, reopen, session, sha, web_call)

FINDINGS = [f"H2I-B0{i}" for i in range(2, 9)] + ["H2J-B01"]
fx, reviews, db, guarded = r22.fx, r22.reviews, r22.db, r22.guarded  # fixtures shared with the R22 module
DRIVE = h2.MAIN.fake
TRACE = {}


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


# ---------------------------------------------------------------- deterministic interleaving
class Bg:
    """Runs one complete operation in its own thread (and its own connections)."""

    def __init__(self, fn):
        self.result, self.error, self.done = None, None, threading.Event()
        threading.Thread(target=self._run, args=(fn,), daemon=True).start()

    def _run(self, fn):
        try:
            self.result = fn()
        except BaseException as e:  # noqa: BLE001 (re-raised in get)
            self.error = e
        finally:
            self.done.set()

    def get(self, timeout=30):
        assert self.done.wait(timeout), "the operation did not finish"
        if self.error is not None:
            raise self.error
        return self.result


def blocked_by(holder_pid):
    """REV-024 H2K-N01: the backends PostgreSQL reports blocked by ``holder_pid`` (pg_blocking_pids)."""
    return [r[0] for r in super_sql("SELECT pid FROM pg_stat_activity WHERE %s = ANY (pg_blocking_pids(pid))",
                                    [holder_pid])]


def until(pred, what, timeout=30):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if pred():
            return
        time.sleep(0.01)  # polling an observed state, not a sleep taken as evidence
    raise AssertionError(f"timed out waiting for {what}")


def waits_on_lock(*ops, holder):
    """Asserts that every operation is blocked by the backend ``holder`` (H2K-N01: by PID, not by counting lock
    waiters): either all are seen blocked by it, or one finished first (which fails the assertion)."""
    until(lambda: any(o.done.is_set() for o in ops) or len(blocked_by(holder)) >= len(ops),
          "the operations to block on the holder's lock")
    finished = [i for i, o in enumerate(ops) if o.done.is_set()]
    assert not finished, f"operation(s) {finished} did not wait: {[ops[i].result or ops[i].error for i in finished]}"


# ---------------------------------------------------------------- H2I-B08 fence before binding
@finding("H2I-B08")
def test_an_old_binding_request_queued_through_a_deployment_transition_writes_nothing(fx):
    old, sub, tok = binding(), fx["sub"], secrets.token_hex(16)
    used = super_sql("SELECT coalesce(sum(used), 0) FROM tfai_dcr_day")[0][0]
    sessions = super_sql("SELECT count(*) FROM tfai_web_session")[0][0]
    batch = str(uuid.uuid4())
    maintenance(True)
    tr = psycopg.connect(migrator_dsn())  # the transition: maintenance off with a new epoch, in one transaction
    try:
        tr.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")
        tr.execute("SELECT tfai_op_epoch_bump('{}'::jsonb)")
        tr.execute("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")
        reqs = [Bg(lambda: app("SELECT tfai_dcr_reserve(%s::jsonb)", json.dumps(old))),
                Bg(lambda: call_bound(old, "source_batch_open", {**cred_of(fx["owner"]), "client_id": "claude-client"},
                                      {"company_id": str(fx["A"]), "batch_id": batch})),
                Bg(lambda: app("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", json.dumps(old), sha(sub),
                               sha(tok), sha("csrf" + tok)))]
        waits_on_lock(*reqs, holder=tr.info.backend_pid)
        tr.commit()
    finally:
        tr.close()
        maintenance(False)
    assert [r.get()["code"] for r in reqs] == ["E-BINDING-MISMATCH"] * 3
    assert super_sql("SELECT coalesce(sum(used), 0) FROM tfai_dcr_day")[0][0] == used
    assert super_sql("SELECT count(*) FROM tfai_web_session")[0][0] == sessions
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    assert app("SELECT tfai_dcr_reserve(%s::jsonb)", json.dumps(binding()))["ok"]  # the new binding works


@finding("H2I-B08")
def test_health_and_sign_out_stay_available_in_maintenance(fx):
    token = session(fx)
    maintenance(True)
    try:
        assert app("SELECT tfai_health(%s::jsonb)", json.dumps(binding()))["ok"]
        assert r22.web("tfai_web_session_close", sha(token))["ok"]
    finally:
        maintenance(False)
    assert web_call(token, "company_list")["code"] == "E-WEB-SESSION"


# ---------------------------------------------------------------- H2I-B06 expiry at the decision
@pytest.fixture(scope="module")
def books(fx):
    """A bank account and statement mapping of company A for fresh proposals (prepared by the USER member)."""
    u, a = fx["user"], fx["A"]
    acct = settle(u, "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Savings", identifier="8765")["account_id"]
    mapping = ok(u, "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"u": {"USER-A": u, "OWNER-A": fx["owner"]}, "A": a, "acct": acct, "map": mapping, "n": [10]}


def new_proposal(fx, books):
    """A fresh proposal of company A waiting for the Owner's approval (synthetic)."""
    u, a = fx["user"], fx["A"]
    ev, _ = event(books)
    p = ok(u, "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev, content={
        "entry_date": "2026-03-16", "memo": "Synthetic B06 chair", "lines": [
            {"account": "6200 Office", "side": "DEBIT", "amount": "120.00", "currency": "CAD"},
            {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]})
    p = ok(u, "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p = ok(u, "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    return p["proposal_id"]


def pending(fx, books, token):
    p = new_proposal(fx, books)
    g = web_call(token, "proposal_get", company_id=str(fx["A"]), proposal_id=p)
    assert g["ok"], g
    return p, g


def proposal_state(p):
    return super_sql("SELECT status, lock_version FROM tfai_proposal WHERE id = %s", [p])[0]


@finding("H2I-B06")
@pytest.mark.parametrize("held", ["company write lock", "write fence"])
def test_a_session_that_expires_while_its_decision_waits_for_locks_decides_nothing(fx, books, held):
    token = session(fx)
    p, g = pending(fx, books, token)
    before, audit = proposal_state(p), last_audit()
    hold = psycopg.connect(super_dsn())
    try:
        if held == "company write lock":
            hold.execute("SELECT 1 FROM tfai_company WHERE id = %s FOR UPDATE", [str(fx["A"])])
        else:
            hold.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")
        dec = Bg(lambda: web_call(token, "proposal_decide", company_id=str(fx["A"]), proposal_id=p,
                                  lock_version=g["lock_version"], version_no=g["version_no"],
                                  content_sha256=g["content_sha256"], decision="REJECT"))
        waits_on_lock(dec, holder=hold.info.backend_pid)
        super_sql("UPDATE tfai_web_session SET expires_at = clock_timestamp() - interval '1 second' "
                  "WHERE token_sha256 = %s", [sha(token)])  # the session expires while the decision waits
        hold.commit()
    finally:
        hold.close()
    assert dec.get()["code"] == "E-WEB-SESSION"
    assert proposal_state(p) == before
    assert channels(audit) == []


@finding("H2I-B06")
def test_a_session_that_stays_valid_decides_after_waiting(fx, books):
    token = session(fx)
    p, g = pending(fx, books, token)
    hold = psycopg.connect(super_dsn())
    try:
        hold.execute("SELECT 1 FROM tfai_company WHERE id = %s FOR UPDATE", [str(fx["A"])])
        dec = Bg(lambda: web_call(token, "proposal_decide", company_id=str(fx["A"]), proposal_id=p,
                                  lock_version=g["lock_version"], version_no=g["version_no"],
                                  content_sha256=g["content_sha256"], decision="REJECT"))
        waits_on_lock(dec, holder=hold.info.backend_pid)
        hold.commit()
    finally:
        hold.close()
    assert dec.get()["ok"]
    assert proposal_state(p)[0] == "REJECTED"


# ---------------------------------------------------------------- H2I-B07 / H2J-B01 channel entry points
def session_cred(token):
    u, c = super_sql("SELECT user_id, connection_id FROM tfai_web_session WHERE token_sha256 = %s", [sha(token)])[0]
    return {"user_id": str(u), "connection_id": str(c)}


@finding("H2J-B01", "H2I-B07")
def test_the_shared_dispatcher_is_not_callable_by_the_runtime(fx):
    token = session(fx)
    cred, batch, audit = session_cred(token), str(uuid.uuid4()), last_audit()
    stale = {**binding(), "deploy_epoch": "0"}
    for channel in ({"kind": "APP", "client_id": "web-app", "session_token_sha256": sha(token), "binding": stale},
                    {"kind": "MCP", "client_id": "forged-client"}):
        with pytest.raises((psycopg.errors.UndefinedFunction, psycopg.errors.InsufficientPrivilege)):
            app("SELECT tfai_api_dispatch(%s, %s::jsonb, %s::jsonb, %s::jsonb)", "source_batch_open",
                json.dumps(cred), json.dumps({"company_id": str(fx["A"]), "batch_id": batch}), json.dumps(channel))
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    assert channels(audit) == []


def entry_app(b, tool, token):
    return app("SELECT tfai_call_entry_app(%s::jsonb, %s, %s)", json.dumps(b), sha(token), tool)


@finding("H2J-B01", "H2I-B07")
def test_an_app_channel_is_established_only_for_an_approval_tool_on_a_live_session_and_binding(fx):
    token = session(fx)
    cred, batch, audit = session_cred(token), str(uuid.uuid4()), last_audit()
    assert entry_app(binding(), "source_batch_open", token)["code"] == "E-UNKNOWN-TOOL"
    assert entry_app(binding(), "company_list", "forged")["code"] == "E-WEB-SESSION"
    assert entry_app({**binding(), "deploy_epoch": "0"}, "company_list", token)["code"] == "E-BINDING-MISMATCH"
    assert call_bound(binding(), "company_list", {**cred, "client_id": "bad<client>"})["code"] == "E-CHANNEL"
    # an APP entry opened for an approval tool does not carry over to another tool in the same transaction
    with psycopg.connect(app_dsn()) as conn:
        e = conn.execute("SELECT tfai_call_entry_app(%s::jsonb, %s, 'company_list')",
                         [json.dumps(binding()), sha(token)]).fetchone()[0]
        assert e["ok"], e
        r = conn.execute("SELECT tfai_api_call('source_batch_open', %s::jsonb, %s::jsonb)",
                         [json.dumps(cred), json.dumps({"company_id": str(fx["A"]), "batch_id": batch})]).fetchone()[0]
        assert r["code"] == "E-CHANNEL"
        conn.commit()
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    assert channels(audit) == []


@finding("H2I-B07")
def test_no_channel_or_client_label_is_taken_from_an_argument(fx):
    o, a, audit = fx["owner"], fx["A"], last_audit()

    def bound(extra, **inp):  # REV-024: the bound call carries the Worker's proof for the client id it names
        cred = {**cred_of(o), **extra}
        return call_bound(binding(), "source_batch_open", cred,
                          {"company_id": str(a), "batch_id": str(uuid.uuid4()), **inp},
                          client_id=cred.get("client_id", ""))

    # the local runtime call has no channel, whatever its credential claims
    assert app("SELECT tfai_api_call('source_batch_open', %s::jsonb, %s::jsonb)",
               json.dumps({**cred_of(o), "kind": "APP", "channel": "APP", "client_id": "web-app"}),
               json.dumps({"company_id": str(a), "batch_id": str(uuid.uuid4())}))["ok"]
    # the bound path refuses a missing or malformed client id instead of rewriting it
    assert bound({"client_id": "dcr-client<script>"})["code"] == "E-CHANNEL"
    assert bound({})["code"] == "E-CHANNEL"
    assert bound({"client_id": "claude-client", "channel": "APP"})["ok"]
    assert [c[:3] for c in channels(audit)] == [("MCP", "claude-client", "tool:source_batch_open")]


# ---------------------------------------------------------------- H2I-B02 bound export generation
@pytest.fixture()
def ex(fx, db):
    return {"u": {"OWNER": fx["owner"]}, "db": db, "w": FakeWriter(DRIVE), "n": [0], "acct": {}}


def readbacks(eid):
    return super_sql("SELECT ok, reason, exports_root_version FROM tfai_export_readback WHERE export_id = %s "
                     "ORDER BY id", [eid])


@finding("H2I-B02")
def test_a_readback_after_the_same_folder_is_registered_again_is_not_current_and_completes_nothing(ex, fx):
    cid = i3.company(ex, "B02G")
    memo = i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    i3.write(ex, eid)
    folder = i3.exports_root(cid)[0]
    h2.register_root(cid, "EXPORTS", folder_id=folder, chain=[h2.MY_DRIVE])  # the same folder, generation 2
    assert super_sql("SELECT root_version FROM tfai_drive_root WHERE company_id = %s AND role = 'EXPORTS' "
                     "AND valid_to IS NULL", [str(cid)])[0][0] == 2
    n = len(readbacks(eid))
    done = i3.finalize(ex, eid)  # reads every upload back again, now under generation 2
    assert done["result"] == "INCOMPLETE"
    assert {(ok, reason) for ok, reason, _ in readbacks(eid)[n:]} == {(False, "E-EXPORT-READBACK-GENERATION")}
    assert super_sql("SELECT tfai_export_package_current(%s, %s)", [str(cid), eid])[0][0] is False
    assert call(fx["owner"], "custody_record", company_id=str(cid), status="COMPLETE", evidence_source_id=memo,
                export_id=eid)["code"] == "E-EXPORT-INCOMPLETE"
    with pytest.raises(custody.CustodyError, match="E-EXPORT-ROOT-CHANGED"):
        i3.write(ex, eid)  # nothing more is written into the old generation's destination


def slow_first_upload(w):
    entered, release, orig = threading.Event(), threading.Event(), w.upload

    def upload(name, parent, data, mime):
        if not entered.is_set():
            entered.set()
            assert release.wait(30)
        return orig(name, parent, data, mime)
    w.upload = upload
    return entered, release


@finding("H2I-B02")
def test_a_root_registration_waits_for_an_upload_in_flight(ex):
    cid = i3.company(ex, "B02U")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    entered, release = slow_first_upload(ex["w"])
    write = Bg(lambda: i3.write(ex, eid))
    until(entered.is_set, "the first upload to start")
    new_root = ex["w"].create_folder("TFAI-Exports-replacement", "root")
    reg_db = custody.OperatorDB(psycopg.connect(migrator_dsn(), autocommit=True))
    reg = Bg(lambda: custody._register_root(reg_db, DRIVE, cid, "EXPORTS", new_root, "op"))
    try:
        waits_on_lock(reg, holder=ex["db"].conn.info.backend_pid)  # the registry is held across the upload
    finally:
        release.set()
    with pytest.raises(custody.CustodyError, match="E-EXPORT-ROOT-CHANGED"):
        write.get()  # the next item sees the new generation before anything more is uploaded
    reg.get()
    reg_db.conn.close()
    assert ex["w"].uploads == 1
    assert super_sql("SELECT count(*) FROM tfai_export_entry WHERE export_id = %s", [eid])[0][0] == 1


# ---------------------------------------------------------------- H2I-B03 compliance decision binding
@finding("H2I-B03")
def test_a_new_decision_waits_for_an_upload_in_flight_and_ends_the_operation(ex, fx, guarded):
    cid = i3.company(ex, "B03U")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    entered, release = slow_first_upload(ex["w"])
    write = Bg(lambda: i3.write(ex, eid))
    until(entered.is_set, "the first upload to start")
    dec = Bg(lambda: decide(fx, fx["tmp"]))  # a new decision (same paths, account and projects)
    try:
        waits_on_lock(dec, holder=ex["db"].conn.info.backend_pid)
    finally:
        release.set()
    with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-STALE"):
        write.get()
    dec.get()
    assert ex["w"].uploads == 1


def placed_candidate(fx, name):
    c = h2.candidate(fx["user"], fx["A"], name)
    roots = h2.roots(fx["A"])
    d = f"Synthetic B03 {uuid.uuid4().hex}\n".encode()
    DRIVE.add_file(c["inbox_file_id"], roots["INBOX"]["folder_id"], d, "text/plain")
    DRIVE.add_file(c["copy_file_id"], roots["PROCESSED"]["folder_id"], d, "text/plain")
    return c


def r24_operator_pid():
    """The backend of this thread's Operator connection (the commands' Django connection)."""
    from django.db import connections
    from tenancy.operator import operator_alias
    c = connections[operator_alias()]
    c.ensure_connection()
    return c.connection.info.backend_pid


def run_in_thread(fn):
    t = threading.Thread(target=fn)
    t.start()
    t.join(30)


@finding("H2I-B03")
@pytest.mark.parametrize("change", ["another account", "reopen then decide again"])
def test_a_decision_replaced_during_a_running_command_refuses_its_later_commits(fx, guarded, monkeypatch, change):
    c = placed_candidate(fx, f"b03-{secrets.token_hex(2)}.txt")
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: DRIVE)
    pid = r24_operator_pid()
    changes = []

    def replace(_f):  # between the command's start check and its commit, in another connection; REV-024: a Google
        # request in flight holds the compliance binding, so the change is serialized behind it (not joined here)
        fn = ((lambda: decide(fx, fx["tmp"], account="other@synthetic.invalid")) if change == "another account"
              else (lambda: (reopen(fx, "VERIFIER"), decide(fx, fx["tmp"]))))
        changes.append(Bg(fn))
        until(lambda: changes[0].done.is_set() or blocked_by(pid), "the change to settle")
    DRIVE.on_download[c["copy_file_id"]] = replace
    try:
        with pytest.raises(CommandError, match="E-COMPLIANCE-STALE"):
            call_command("tfai_source_verify", batch=c["batch_id"], actor=fx["owner"].email, stdout=io.StringIO())
    finally:
        DRIVE.on_download.pop(c["copy_file_id"], None)
    changes[0].get()
    assert super_sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [c["source_id"]])[0][0] == "PENDING"
    assert not super_sql("SELECT 1 FROM tfai_verification_receipt WHERE source_id = %s", [c["source_id"]])


@finding("H2I-B03")
def test_a_commit_outside_a_bound_operation_is_refused(fx):
    c = placed_candidate(fx, "b03-unbound.txt")
    data = DRIVE.data[c["copy_file_id"]]
    payload = h2.commit_payload(fx["A"], c, data, "text/plain", text=data.decode())
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:  # no operation: path status alone is not enough
        with pytest.raises(psycopg.Error, match="E-COMPLIANCE-UNBOUND"):
            conn.execute("SELECT tfai_op_source_verify_commit(%s::jsonb)", [json.dumps(payload, default=str)])
    assert super_sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [c["source_id"]])[0][0] == "PENDING"


# ---------------------------------------------------------------- H2I-B05 drill bound to its deployment
@finding("H2I-B05")
def test_a_completed_drill_cannot_be_recertified_on_a_newer_deployment(fx, db):
    call_command("tfai_deployment_record", release_record=str(release_record(fx["tmp"], "b" * 40)),
                 worker_version_id="synthetic-b05-d1", stdout=io.StringIO())
    cid, backup, srcs = drill_setup(fx, db)
    attest(fx, cid, backup)
    for s in srcs:
        DRIVE.trash(s["copy"])
    h2.MAIN.sweep(cid)
    recover_all(fx, db, cid, srcs)
    first = record_drill(fx, cid)
    call_command("tfai_deployment_record", release_record=str(release_record(fx["tmp"], "b" * 40)),
                 worker_version_id="synthetic-b05-d2", stdout=io.StringIO())  # same release, digest and epoch
    receipts = super_sql("SELECT count(*) FROM tfai_drill_receipt")[0][0]
    with pytest.raises(CommandError, match="E-DRILL-DEPLOYMENT"):
        record_drill(fx, cid)  # the exercise ran on the earlier deployment
    assert super_sql("SELECT count(*) FROM tfai_drill_receipt")[0][0] == receipts
    st = op("SELECT tfai_op_admission_state()")
    assert st["drill_receipt"]["id"] == first["drill_receipt_id"]
    assert st["drill_receipt"]["deployment_id"] != st["deployment"]["id"]  # admission is stale until a new drill


# ---------------------------------------------------------------- H2I-B04 authoritative review sequence
def d16(rid, reviewed, rows, verdict="APPROVE"):
    return (f"REVIEW-RECORD {rid}\n\n| Field | Value |\n|---|---|\n| Commit reviewed | `{reviewed}` |\n"
            f"| Verdict | {verdict} |\n\n| Finding | Disposition |\n|---|---|\n{rows}")


@pytest.fixture()
def seq(reviews):
    """Three later D-16 records on the synthetic repository: X closes H2-B05, Y (newer) reopens it; the final
    implementation reviews either close it (CL), say nothing of it (SI), or also carry a malformed row (MF)."""
    rv = reviews
    c1 = rv["c1"]
    recs = {"X": ("TFAI-REV-SYN-005", 105, d16("TFAI-REV-SYN-005", c1, "| H2-B05 | CLOSED |\n", "REQUEST_CHANGES")),
            "Y": ("TFAI-REV-SYN-006", 107, d16("TFAI-REV-SYN-006", c1, "| H2-B05 | REOPENED — synthetic |\n",
                                               "REQUEST_CHANGES")),
            "SI": ("TFAI-REV-SYN-008", 109, d16("TFAI-REV-SYN-008", c1, "| H2-B02 | NOT REOPENED |\n")),
            "CL": ("TFAI-REV-SYN-009", 111, d16("TFAI-REV-SYN-009", c1, "| H2-B05 | CLOSED |\n")),
            "MF": ("TFAI-REV-SYN-010", 113, d16("TFAI-REV-SYN-010", c1, "| H2-B05 | CLOSED |\n| H2-B07 | RESOLVED |\n"))}
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "later stored records")
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    for rid, n, body in recs.values():
        gh.add(n, f"REVIEW-REQUEST {rid}\n**Commit to review:** `{c1[:7]}`\n")
        gh.add(n + 1, body)
    base = [dict(r) for r in rv["list"]["records"]]
    base[-1]["implementation_review"] = False

    def lst(*keys):
        out = list(base)
        for k in keys:
            rid, n, _ = recs[k]
            out.append({"id": rid, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": n,
                        "record_comment_id": n + 1, "provenance_confirmed": True,
                        "implementation_review": k == keys[-1]})
        return {**rv["list"], "records": out}
    return {**rv, "c3": c3, "gh": gh, "lst": lst, "recs": recs}


def check(sq, lst, gh=None, tested=None):
    return admission.check_reviews(sq["repo"], lst, tested or sq["c3"], gh or sq["gh"])


def refused(sq, lst, **kw):
    with pytest.raises(admission.AdmissionRefused) as e:
        check(sq, lst, **kw)
    return str(e.value)


@finding("H2I-B04")
def test_records_must_be_listed_in_their_authoritative_review_order(seq):
    sq = seq
    _, findings = check(sq, sq["lst"]("X", "Y", "CL"))  # in order, and the final review closes H2-B05
    assert findings["H2-B05"] == "CLOSED"
    # the older closure placed after the newer reopening does not erase it
    assert "not in review order" in refused(sq, sq["lst"]("Y", "X", "SI"))


@finding("H2I-B04")
def test_the_final_review_must_dispose_of_every_outstanding_blocker(seq):
    sq = seq
    msg = refused(sq, sq["lst"]("X", "Y", "SI"))
    assert "H2-B05: latest disposition OPEN" in msg
    assert "TFAI-REV-SYN-008: the final review does not dispose of outstanding H2-B05" in msg


@finding("H2I-B04")
def test_conflicting_designations_and_malformed_dispositions_refuse(seq):
    sq = seq
    gh = FakeGitHub()
    gh.comments = dict(sq["gh"].comments)
    gh.add(111, f"REVIEW-REQUEST TFAI-REV-SYN-009\n**Commit to review:** `{sq['c1'][:7]}`\n"
                f"**Commit to review:** `{sq['c0'][:7]}`\n")
    assert "conflicting or repeated commit designation" in refused(sq, sq["lst"]("X", "Y", "CL"), gh=gh)
    assert "malformed disposition for H2-B07" in refused(sq, sq["lst"]("X", "Y", "MF"))


@finding("H2I-B04")
def test_the_tested_commit_must_descend_from_the_reviewed_commit(reviews):
    rv = reviews
    repo = rv["repo"]
    i5.gitc(repo, "checkout", "-q", "-b", "side", rv["c0"])
    try:
        i5.commit_files(repo, {"src/app.py": "print('synthetic')\n"}, "the same tree, not the reviewed commit")
        _, body = admission.stored_body(repo, rv["c2"], i5.D16_ID)
        side = i5.commit_files(repo, {f"docs/reviews/independent/{i5.D16_ID}.md": i5.stored(body),
                                      "evidence/run.log": "synthetic\n"}, "evidence")
        assert not i5.gitc(repo, "diff", "--name-only", rv["c1"], side, "--", "src")  # no source difference
        with pytest.raises(admission.AdmissionRefused, match="is not an ancestor of the tested commit"):
            admission.check_reviews(repo, rv["list"], side, rv["gh"])
    finally:
        i5.gitc(repo, "checkout", "-q", "-")


# ---------------------------------------------------------------- traceability
def test_every_rev023_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
