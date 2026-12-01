"""REV-024 corrections (TFAI-MVP-REV-CHATGPT-024): regression cases for the residual failures of H2I-B02, H2I-B03,
H2I-B04 and H2I-B07, each traced with ``@finding`` (advice H2K-N01: every concurrency case asserts that the full
operation is blocked by the specific backend that holds the lock, through pg_blocking_pids).

The concurrency cases are deterministic: a real operation is paused at a named point (a Drive call of the synthetic
Drive, or a table lock on the row it is about to insert), the competing operation is started, and the case waits until
PostgreSQL reports it blocked by the paused operation's backend (or until it finishes, which fails the case).
Synthetic data only."""
import hashlib
import hmac
import io
import json
import secrets
import threading
import time
import urllib.parse
import urllib.request
import uuid

import psycopg
import pytest
from django.core.management import CommandError, call_command
from django.db import connections

from operations import admission
from sources import custody
from sources.management import _custody_cli as cli
from tenancy.operator import operator_alias

from . import h2
from . import test_h2_i3_export as i3
from . import test_h2_i5_admission as i5
from . import test_h2_r22_corrections as r22
from . import test_h2_r23_corrections as r23
from .conftest import TEST_DRIVE_ACCOUNT, app_dsn, migrator_dsn, super_dsn, super_sql
from .fake_drive import FakeWriter
from .mcp import call, cred_of
from .test_h2_i5_admission import REPO, FakeGitHub
from .test_h2_r22_corrections import app, binding, channels, decide, last_audit, reopen
from .test_h2_r23_corrections import Bg, d16, placed_candidate, until

FINDINGS = ["H2I-B02", "H2I-B03", "H2I-B04", "H2I-B07"]
fx, reviews, db, guarded = r22.fx, r22.reviews, r22.db, r22.guarded
DRIVE = h2.MAIN.fake
TRACE = {}
TEST_CHANNEL_KEY = "5e" * 32  # the synthetic channel key of the test databases (tests/conftest.py)


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


# ---------------------------------------------------------------- H2K-N01: PID-specific lock waits
def blocked_by(holder_pid):
    """Backends that PostgreSQL reports blocked by ``holder_pid``."""
    return [r[0] for r in super_sql("SELECT pid FROM pg_stat_activity WHERE %s = ANY (pg_blocking_pids(pid))",
                                    [holder_pid])]


def waits_on(op, holder_pid, what):
    until(lambda: op.done.is_set() or blocked_by(holder_pid), what)
    assert not op.done.is_set(), f"{what}: it did not wait ({op.result!r} {op.error!r})"


def start_and_settle(fn, holder_pid):
    """Starts a competing operation and returns once it has finished or is blocked by ``holder_pid``."""
    op = Bg(fn)
    until(lambda: op.done.is_set() or blocked_by(holder_pid), "the competing operation to settle")
    return op


def operator_pid():
    """The backend of the Operator connection of this thread (the commands' Django connection)."""
    c = connections[operator_alias()]
    c.ensure_connection()
    return c.connection.info.backend_pid


class Recording:
    """The synthetic Drive (or writer) as a command sees it: records every request; ``after`` runs a hook once
    after the first call of a method (inside that call, as a Google request in flight)."""

    def __init__(self, inner, calls, after=None, block=None):
        self.inner, self.calls, self.after, self.block = inner, calls, dict(after or {}), block

    def __getattr__(self, name):
        target = getattr(self.inner, name)
        if not callable(target):
            return target

        def run(*a, **k):
            self.calls.append(name)
            if self.block and self.block[0] == name:
                self.block[1].set()
                assert self.block[2].wait(30)
                self.block = None
            out = target(*a, **k)
            if name == "download":
                out = list(out)
            hook = self.after.pop(name, None)
            if hook:
                hook()
            return out
        return run


# ---------------------------------------------------------------- H2I-B07 MCP client provenance
def proof(cred, tool, client_id, key=TEST_CHANNEL_KEY, ts=None, nonce=None):
    """The Worker's proof of its verified OAuth grant for one call (HMAC-SHA256 with the channel key)."""
    ts = int(time.time()) if ts is None else ts
    nonce = nonce or secrets.token_hex(16)
    msg = "|".join(["TFAI-MCP-1", binding()["instance_uid"], client_id, str(cred["user_id"]), str(cred["connection_id"]),
                    tool, str(ts), nonce])
    return {"client_id": client_id, "ts": ts, "nonce": nonce,
            "mac": hmac.new(bytes.fromhex(key), msg.encode(), hashlib.sha256).hexdigest()}


def bound5(cred, tool, inp, prf):
    return app("SELECT tfai_api_call_bound(%s::jsonb, %s, %s::jsonb, %s::jsonb, %s::jsonb)", json.dumps(binding()), tool,
               json.dumps(cred), json.dumps(inp), json.dumps(prf))


@finding("H2I-B07")
def test_no_runtime_callable_function_selects_a_channel(fx):
    assert not super_sql("SELECT proname FROM pg_proc WHERE proname IN ('tfai_call_entry_open', 'tfai_api_dispatch')")
    rows = super_sql("SELECT p.proname, pg_get_function_identity_arguments(p.oid) FROM pg_proc p "
                     "WHERE has_function_privilege('tfai_app', p.oid, 'EXECUTE') AND p.pronamespace = 'public'::regnamespace "
                     "AND (p.proname LIKE 'tfai\\_call\\_entry%%' OR p.proname IN ('tfai_api_call', 'tfai_api_call_bound', "
                     "'tfai_web_call'))")
    assert rows and not [r for r in rows if "kind" in r[1] or "channel" in r[1]], rows


@finding("H2I-B07")
def test_a_local_runtime_connection_cannot_claim_an_mcp_client_without_the_workers_grant_proof(fx):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    audit, batch = last_audit(), str(uuid.uuid4())
    inp = {"company_id": str(a), "batch_id": batch}
    # the pre-REV-024 bound call without a proof: gone, or refused
    try:
        r = app("SELECT tfai_api_call_bound(%s::jsonb, 'source_batch_open', %s::jsonb, %s::jsonb)",
                json.dumps(binding()), json.dumps(cred), json.dumps(inp))
        assert r.get("ok") is not True, r
    except psycopg.errors.UndefinedFunction:
        pass
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    assert channels(audit) == []
    # a well-formed client label is not enough: the proof must be the Worker's, for this call, once
    good = proof(cred, "source_batch_open", "claude-client")
    for bad in ({}, proof(cred, "source_batch_open", "claude-client", key="11" * 32),
                proof(cred, "company_list", "claude-client"), {**good, "client_id": "other-client"},
                proof({**cred, "user_id": "1"}, "source_batch_open", "claude-client"), proof(cred, "source_batch_open", "claude-client", ts=1)):
        assert bound5(cred, "source_batch_open", inp, bad)["code"] == "E-CHANNEL", bad
    assert not super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch])
    assert channels(audit) == []
    assert bound5(cred, "source_batch_open", inp, good)["ok"]
    assert bound5(cred, "source_batch_open", {**inp, "batch_id": str(uuid.uuid4())}, good)["code"] == "E-CHANNEL"  # replay
    assert [c[:3] for c in channels(audit)] == [("MCP", "claude-client", "tool:source_batch_open")]


# ---------------------------------------------------------------- H2I-B03 every Google access is fenced
@finding("H2I-B03")
def test_a_reopen_after_the_start_check_stops_the_first_google_request(fx, guarded, monkeypatch):
    c = placed_candidate(fx, "b03-first.txt")
    calls = []

    def construct(*a, **k):  # after the start check, before any Google request
        r23.run_in_thread(lambda: reopen(fx, "VERIFIER"))
        return Recording(DRIVE, calls)
    monkeypatch.setattr(cli, "drive_client", construct)
    with pytest.raises(CommandError, match="E-COMPLIANCE-STALE"):
        call_command("tfai_source_verify", batch=c["batch_id"], report=True, stdout=io.StringIO())
    assert calls == []


@finding("H2I-B03")
@pytest.mark.parametrize("report", [True, False])
def test_a_reopen_during_a_google_request_stops_the_next_one(fx, guarded, monkeypatch, report):
    c = placed_candidate(fx, f"b03-next-{secrets.token_hex(2)}.txt")
    calls, seen = [], []
    pid = operator_pid()

    def reopen_now():  # a Google request is in flight; the reopen is serialized behind it
        start_and_settle(lambda: reopen(fx, "VERIFIER"), pid)
        seen.append(len(calls))
    first = "children" if report else "download"
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: Recording(DRIVE, calls, after={first: reopen_now}))
    with pytest.raises(CommandError, match="E-COMPLIANCE-STALE"):
        call_command("tfai_source_verify", batch=c["batch_id"], report=report, actor=fx["owner"].email,
                     stdout=io.StringIO())
    assert seen and calls[seen[0]:] == [], calls  # no request after the reopen
    assert super_sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [c["source_id"]])[0][0] == "PENDING"


@finding("H2I-B03")
def test_a_decision_waits_for_a_google_request_in_flight(fx, guarded):
    c = placed_candidate(fx, "b03-inflight.txt")
    entered, release, calls = threading.Event(), threading.Event(), []
    dbx = custody.OperatorDB(psycopg.connect(migrator_dsn(), autocommit=True))
    reader = Recording(DRIVE, calls, block=("download", entered, release))
    run = Bg(lambda: custody.verify_batch(dbx, reader, c["batch_id"], fx["owner"].email, i5.BUDGET))
    try:
        until(entered.is_set, "the media read to start")
        dec = Bg(lambda: decide(fx, fx["tmp"]))
        waits_on(dec, dbx.conn.info.backend_pid, "the decision behind the media read")
    finally:
        release.set()
    with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-STALE"):
        run.get()
    dec.get()
    dbx.conn.close()
    assert calls.count("download") == 1


@finding("H2I-B03")
def test_the_sign_in_revalidates_before_the_token_exchange(fx, guarded, monkeypatch):
    exchanged = []

    class Auth:
        def authorization_url(self, redirect, state, challenge):
            return "https://accounts.example/auth?" + urllib.parse.urlencode({"redirect_uri": redirect, "state": state})

        def exchange(self, code, verifier, redirect):
            exchanged.append(code)

    class Client:
        auth = Auth()

    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: Client())

    class Browser(io.StringIO):  # the Owner signs in; meanwhile the path is reopened
        def write(self, s):
            if s.startswith("https://accounts.example/auth?"):
                q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(s.strip()).query))

                def owner():
                    reopen(fx, "VERIFIER")
                    urllib.request.urlopen(f"{q['redirect_uri']}/?code=synthetic-code&state={q['state']}",  # noqa: S310
                                           timeout=10).read()
                threading.Thread(target=owner).start()
            return super().write(s)
    with pytest.raises(CommandError, match="E-COMPLIANCE-STALE"):
        call_command("tfai_drive_login", stdout=Browser())
    assert exchanged == []


# ---------------------------------------------------------------- H2I-B02 source, destination, completion
@pytest.fixture()
def ex(fx, db):
    return {"u": {"OWNER": fx["owner"]}, "db": db, "w": FakeWriter(DRIVE), "n": [0], "acct": {}}


def current_root(cid, role):
    return super_sql("SELECT folder_id, root_version FROM tfai_drive_root WHERE company_id = %s AND role = %s "
                     "AND valid_to IS NULL", [str(cid), role])[0]


@finding("H2I-B02")
def test_a_processed_root_replaced_after_the_source_check_never_sees_an_upload_of_that_source(ex):
    cid = i3.company(ex, "B02P")
    sid = i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    copy = next(i for i in i3.get(ex, eid)["items"] if i["item"] == sid)["copy_file_id"]
    pid = ex["db"].conn.info.backend_pid
    state, reg = {"read": False}, []

    class Reader(Recording):
        def __getattr__(self, name):
            fn = super().__getattr__(name)
            if name == "download":
                def download(file_id, *a, **k):
                    out = fn(file_id, *a, **k)
                    if file_id == copy:
                        state["read"] = True  # the source copy has been read; its upload comes next
                    return out
                return download
            if name != "get":
                return fn

            def get(file_id, *a, **k):
                out = fn(file_id, *a, **k)
                if file_id == dest[0] and state["read"] and not reg:  # the destination observed for the source item
                    reg.append(start_and_settle(lambda: h2.register_root(cid, "PROCESSED"), pid))
                return out
            return get
    calls = []
    reader = Reader(DRIVE, calls)
    uploads, w = [], ex["w"]
    orig = w.upload

    def upload(name, parent, data, mime):
        uploads.append((name, current_root(cid, "PROCESSED")[1]))
        return orig(name, parent, data, mime)
    w.upload = upload
    dest = [None]
    orig_create = w.create_folder

    def create_folder(name, parent):
        f = orig_create(name, parent)
        dest[0] = f
        return f
    w.create_folder = create_folder
    try:
        custody.export_write(ex["db"], reader, w, eid)
    except custody.CustodyError:
        pass
    assert reg, "the replacement was attempted"
    reg[0].get()
    # every source upload happened while the PROCESSED root it was checked under was still the current one
    assert [v for name, v in uploads if name == sid] in ([1], []), uploads


@finding("H2I-B02")
def test_an_exports_root_replaced_before_the_destination_is_created_receives_no_folder(ex):
    cid = i3.company(ex, "B02D")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    w, created = ex["w"], []
    old_root = current_root(cid, "EXPORTS")[0]
    reg_db = custody.OperatorDB(psycopg.connect(migrator_dsn(), autocommit=True))
    pid = ex["db"].conn.info.backend_pid
    orig_get, orig_create = w.get, w.create_folder

    def get(file_id):
        out = orig_get(file_id)
        if file_id == old_root and not created:  # the writer's access check of the root, before anything is written
            new = orig_create("TFAI-Exports-replacement", "root")
            start_and_settle(lambda: custody._register_root(reg_db, DRIVE, cid, "EXPORTS", new, "op"), pid).get()
            created.append("registered")
        return out

    def create_folder(name, parent):
        created.append((parent, current_root(cid, "EXPORTS")[0]))
        return orig_create(name, parent)
    w.get, w.create_folder = get, create_folder
    try:
        custody.export_write(ex["db"], DRIVE, w, eid)
    except custody.CustodyError:
        pass
    reg_db.conn.close()
    folders = [c for c in created if isinstance(c, tuple)]
    assert folders and all(parent == current for parent, current in folders), folders


@finding("H2I-B02")
def test_a_registry_replacement_waits_for_a_completion_in_flight(ex):
    cid = i3.company(ex, "B02F")
    i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    i3.write(ex, eid)
    dbx = custody.OperatorDB(psycopg.connect(migrator_dsn(), autocommit=True))
    hold = psycopg.connect(super_dsn())
    try:
        hold.execute("LOCK TABLE tfai_export_completion IN SHARE MODE")  # pauses the completion at its insert
        fin = Bg(lambda: custody.export_finalize(dbx, DRIVE, eid, ex["u"]["OWNER"].email))
        until(lambda: fin.done.is_set() or blocked_by(hold.info.backend_pid), "the completion to reach its insert")
        assert not fin.done.is_set(), (fin.result, fin.error)
        folder = current_root(cid, "EXPORTS")[0]
        reg = Bg(lambda: h2.register_root(cid, "EXPORTS", folder_id=folder, chain=[h2.MY_DRIVE]))
        waits_on(reg, dbx.conn.info.backend_pid, "the registration behind the completion")
    finally:
        hold.commit()
        hold.close()
    assert fin.get()["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    reg.get()
    dbx.conn.close()
    assert super_sql("SELECT tfai_export_package_current(%s, %s)", [str(cid), eid])[0][0] is False


@finding("H2I-B02")
def test_a_registry_replacement_waits_for_a_custody_transfer_in_flight(ex):
    cid = i3.company(ex, "B02T")
    memo = i3.plain(ex, cid)
    eid = i3.open_export(ex, cid)
    i3.write(ex, eid)
    assert i3.finalize(ex, eid)["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    o = ex["u"]["OWNER"]
    tool = psycopg.connect(app_dsn())
    hold = psycopg.connect(super_dsn())
    try:
        hold.execute("LOCK TABLE tfai_custody_event IN SHARE MODE")  # pauses the transfer at its insert
        xfer = Bg(lambda: tool.execute("SELECT tfai_api_call('custody_record', %s::jsonb, %s::jsonb)", [
            json.dumps(cred_of(o)), json.dumps({"company_id": str(cid), "status": "COMPLETE", "evidence_source_id": memo,
                                                "export_id": eid})]).fetchone()[0])
        until(lambda: xfer.done.is_set() or blocked_by(hold.info.backend_pid), "the transfer to reach its insert")
        assert not xfer.done.is_set(), (xfer.result, xfer.error)
        folder = current_root(cid, "EXPORTS")[0]
        reg = Bg(lambda: h2.register_root(cid, "EXPORTS", folder_id=folder, chain=[h2.MY_DRIVE]))
        waits_on(reg, tool.info.backend_pid, "the registration behind the transfer")
    finally:
        hold.commit()
        hold.close()
    assert xfer.get()["ok"]
    tool.commit()
    tool.close()
    reg.get()


# ---------------------------------------------------------------- H2I-B04 strict record format
@pytest.fixture()
def strict(reviews):
    """Later D-16 records on the synthetic repository: P closes H2-B05; then one newer record per malformed form;
    F is a final implementation review silent on H2-B05."""
    rv = reviews
    c1 = rv["c1"]
    rows = {"P": "| H2-B05 | CLOSED |\n", "PENDING": "| H2-B05 | CLOSED_PENDING |\n", "EMPTY": "| H2-B05 |  |\n",
            "DUP": "| H2-B05 | CLOSED |\n| H2-B05 | CLOSED |\n", "F": "| H2-B02 | NOT REOPENED |\n"}
    recs, n = {}, 120
    for i, (k, row) in enumerate(rows.items()):
        rid = f"TFAI-REV-SYN-0{20 + i}"
        recs[k] = (rid, n + 2 * i, d16(rid, c1, row, "APPROVE" if k == "F" else "REQUEST_CHANGES"))
    rid = "TFAI-REV-SYN-030"
    bad_commit = d16(rid, c1, "| H2-B05 | CLOSED |\n").replace(f"`{c1}`", f"`{c1}zz`")
    recs["BADCOMMIT"] = (rid, 140, bad_commit)
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "strict-format records")
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    for rid, cn, body in recs.values():
        gh.add(cn, f"REVIEW-REQUEST {rid}\n**Commit to review:** `{c1[:7]}`\n")
        gh.add(cn + 1, body)
    base = [dict(r) for r in rv["list"]["records"]]
    base[-1]["implementation_review"] = False

    def lst(*keys):
        out = list(base)
        for k in keys:
            rid, cn, _ = recs[k]
            out.append({"id": rid, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": cn,
                        "record_comment_id": cn + 1, "provenance_confirmed": True, "implementation_review": k == keys[-1]})
        return {**rv["list"], "records": out}
    return {**rv, "c3": c3, "gh": gh, "lst": lst, "recs": recs}


def refused(sq, lst, gh=None):
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(sq["repo"], lst, sq["c3"], gh or sq["gh"])
    return str(e.value)


@finding("H2I-B04")
@pytest.mark.parametrize("newer", ["PENDING", "EMPTY"])
def test_a_malformed_newer_state_after_an_earlier_closure_refuses(strict, newer):
    msg = refused(strict, strict["lst"]("P", newer, "F"))
    assert f"{strict['recs'][newer][0]}: malformed disposition for H2-B05" in msg


@finding("H2I-B04")
def test_a_duplicate_finding_row_refuses(strict):
    assert f"{strict['recs']['DUP'][0]}: duplicate row for H2-B05" in refused(strict, strict["lst"]("P", "DUP", "F"))


@finding("H2I-B04")
def test_a_designation_naming_two_commits_or_a_malformed_reviewed_commit_refuses(strict):
    sq = strict
    rid, cn, _ = sq["recs"]["F"]
    gh = FakeGitHub()
    gh.comments = dict(sq["gh"].comments)
    gh.add(cn, f"REVIEW-REQUEST {rid}\n**Commit to review:** `{sq['c1'][:7]}` (or `{sq['c0'][:7]}`)\n")
    assert f"{rid}: conflicting or repeated commit designation" in refused(sq, sq["lst"]("P", "F"), gh=gh)
    assert "malformed 'Commit reviewed' value" in refused(sq, sq["lst"]("P", "BADCOMMIT"))


# ---------------------------------------------------------------- traceability
def test_every_rev024_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
