"""WP-09a part 2, increment D3: the records a reset, archive or deletion request leaves for the Owner (FSD 1.0 FU-33 (b)
steps 3 and 7, FU-11 item 0 "Reset, archive, delete: screen S12" and "Status"; OPS-015, OPS-016, NFR-013, OPS-009,
UI-017; TFAI-BDR-S3-001 §§3, 4 and 11).

- The readable copy: verify-company --reset-request writes <set>.<company>.readable.zip beside the set (the R0 export
  layout, deterministic, no secret), and K3 takes the verification only with the record of that copy.
- The Daily Log: the reset log row that ends a request queues its Daily Log entry (append-only); the backup agent
  appends it to the Owner's Daily Log after its marker, once, and acknowledges it (the local agent here; K4 in
  worker/test/k4_daily_log.test.mjs, with stand-ins for Apps Script and Google Docs).
- The status view's backup sets and reset log (backup_status), and the S12 pages of the web app, driven through the
  real Worker (worker/test/app_request.mjs).

A synthetic source instance (tests/b19_world.py) with five companies, a synthetic OpenPGP key generated per run, the
local K4 stand-in through the tfai_backup login, and the web app as its SQL client; fresh installations of the same
release are the restore targets, each used once. One company is marked archived by the test as the database superuser
(triggers off) to show the archived pages without a second archive run; it says so where it does. Synthetic data only."""
import hashlib
import io
import json
import os
import re
import secrets
import subprocess
import uuid
import zipfile

import psycopg
import pytest

from operations import bk_agent_client as sig
from operations import recover
from operations.bk_local_agent import Agent, AgentError, LocalDailyLog
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, binding_of, bk_login, register_agent
from .test_wp09a_recover import fresh, recover_cli, refused
from .test_wp09a_reset import Web, clock, later, legal_name, night, request, row, sha, steps, verify, write_ok
from .test_wp09a_reset_execute import confirm, preview, verified
from .test_worker import WORKER, _uri, run_node

ENTRY_ENDS = ("CONFIRMED", "CANCELLED", "ABORTED_BACKUP_UNVERIFIED", "ABORTED_STALE")
S12_RULES = {"F-130", "F-131", "F-132", "F-133", "F-134"}
K4_NODE_TESTS = 5


def esc(s):
    """worker/src/util.js escapeHtml"""
    return re.sub(r"[&<>\"']", lambda m: {"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[m[0]], s)


def fsha(data):
    return hashlib.sha256(data).hexdigest()


@pytest.fixture(scope="module")
def rr(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-records")
    src = Inst("rrec", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-rr"), "--password-file", str(pw))
    books = {n: Books(src, n) for n in ("RRA", "RRB", "RRC", "RRD", "RRE")}
    src.manage("tfai_installation", "--administrator", books["RRA"].owner["email"])  # the backups are those of the installation: its administrator sees them
    web = {n: Web(src, b.owner) for n, b in books.items()}
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    root = tmp / "drive"
    code = register_agent(src, "k4-records")
    agent = Agent(bk_login(src), code, root, binding_of(src), batch=50)
    first = agent.run_cycle()
    assert first["outcome"] == "MATERIALIZED"
    w = {"src": src, "tmp": tmp, "books": books, "web": web, "key": key, "root": root, "agent": agent,
         "agent_id": sig.parse_code(code).agent_id, "first_set": first["set_id"]}
    yield w
    src.sql("DELETE FROM tfai_clock_override")
    key.close()


# ------------------------------------------------------------------------------------------------------ helpers
def entry_of(w, rid):
    return w["src"].sql("SELECT entry_no, log_no, entry, entry_sha256, appended_at, user_id, subject_company::text "
                        "FROM tfai_daily_log_queue WHERE request_id = %s", [rid])


def closing_log_no(w, rid):
    return w["src"].sql("SELECT log_no FROM tfai_reset_log WHERE request_id = %s AND step = ANY (%s)",
                        [rid, list(ENTRY_ENDS)])


def k3_verify(w, rid, record):
    """tfai_bk.reset_verify as the Operator's command calls it (tfai_migrator)."""
    with psycopg.connect(w["src"].migrator_dsn(), autocommit=True) as c:
        return c.execute("SELECT tfai_bk.reset_verify(%s::uuid, %s::jsonb)", [rid, json.dumps(record)]).fetchone()[0]


def app_session(w, n, age_minutes=0):
    """A web session opened as the Worker opens one after Google sign-in (worker/src/web.js): the cookie token, and the
    hash of its CSRF token sha256('csrf:' + token)."""
    web = w["web"][n]
    token = secrets.token_urlsafe(32)
    csrf = fsha(f"csrf:{token}".encode())
    with psycopg.connect(w["src"].app_dsn(), autocommit=True) as c:
        r = web.app(c, "SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", sha(web.sub), sha(token), sha(csrf))
    assert r["ok"], r
    if age_minutes:
        w["src"].sql("UPDATE tfai_web_session SET created_at = created_at - make_interval(mins => %s) "
                     "WHERE token_sha256 = %s", [age_minutes, sha(token)])
    return token


def pages(w, *reqs):
    """The answers of the real Worker to ``reqs`` ({path, method, token, form, headers}), in order."""
    out = w["tmp"] / f"app-{uuid.uuid4().hex}.json"
    fixture = {"dsn": _uri(w["src"].app_dsn()), "binding": w["src"].sql("SELECT public.tfai_op_instance_binding()")[0][0],
               "out": str(out)}
    env = dict(os.environ, TFAI_APP_FIXTURE=json.dumps(fixture), TFAI_APP_REQUESTS=json.dumps(list(reqs)))
    res = subprocess.run(["node", "--import", "./test/register.mjs", "test/app_request.mjs"], cwd=WORKER, env=env,
                         capture_output=True, text=True, timeout=120)
    assert res.returncode == 0, res.stdout[-3000:] + res.stderr[-3000:]
    return json.loads(out.read_text(encoding="utf-8"))


def page(w, token, path, **form):
    return pages(w, {"path": path, "method": "POST" if form else "GET", "token": token, "form": form or None})[0]


def fields(body, form_id=None):
    """The input, select and button tags of the page (of one form): [(tag, name, type, data-rule, value)]."""
    if form_id:
        m = re.search(rf'<form [^>]*id="{form_id}".*?</form>', body, re.S)
        assert m, body[:2000]
        body = m.group(0)
    out = []
    for t in re.findall(r"<(?:input|select|button)\b[^>]*>", body):
        attr = lambda a: (re.search(rf'\b{a}="([^"]*)"', t) or [None, None])[1]  # noqa: E731
        out.append((t.split()[0][1:].rstrip(">"), attr("name"), attr("type"), attr("data-rule"), attr("value")))
    return out


# ------------------------------------------------------------------------- the readable copy beside the set
@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_the_restore_verification_writes_a_readable_copy_beside_the_set(rr):
    src, a = rr["src"], rr["books"]["RRA"]
    rid = request(rr, "RRA")
    sid = night(rr)["set_id"]
    name = f"{sid}.{a.cid}{recover.COPY_SUFFIX}"
    path = rr["root"] / recover.FOLDER / name
    # the copy cannot be written (a folder of that name is in the way): nothing is submitted and the request waits
    path.mkdir()
    res = verify(rr, rid, fresh(rr, "rra1"))
    assert refused(res) == f"E-RECOVER-COPY: the readable copy {name} cannot be written (IsADirectoryError)"
    assert row(rr, rid)["state"] == "BACKED_UP"
    assert not list(path.parent.glob("*.partial"))
    path.rmdir()
    res = verify(rr, rid, fresh(rr, "rra2"))
    assert res.returncode == 0, res.stderr
    q = row(rr, rid)
    assert q["state"] == "VERIFIED"
    data = path.read_bytes()
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        infos = z.infolist()
        files = {i.filename: z.read(i) for i in infos}
    copy = q["verification"]["readable_copy"]
    man = json.loads(files["manifest.json"])
    assert copy == {"format": "TFAI-READABLE-COPY-1", "file": name, "sha256": fsha(data), "bytes": len(data),
                    "set_id": sid, "company_id": a.cid, "tables": len(man["tables"]), "rows": man["rows"],
                    "location": f"TFAI-Backups/{name}"}
    # deterministic: names sorted, fixed member times, deflated; the same files give the same bytes
    names = [i.filename for i in infos]
    assert names == sorted(names)
    assert all(i.date_time == recover.COPY_DATE and i.compress_type == zipfile.ZIP_DEFLATED for i in infos)
    assert recover.copy_bytes(files) == data
    # the R0 export layout: README, manifest, SHA256SUMS of every other file, the company and one JSON line per row
    assert {"README.md", "SHA256SUMS", "company.json", "manifest.json", "members.json"} <= set(names)
    assert all(n in ("README.md", "SHA256SUMS", "company.json", "manifest.json", "members.json")
               or re.fullmatch(r"tables/tfai_[a-z0-9_]+\.jsonl", n) for n in names)
    sums = {ln[66:]: ln[:64] for ln in files["SHA256SUMS"].decode().splitlines()}
    assert sums == {n: fsha(b) for n, b in files.items() if n != "SHA256SUMS"}
    assert (man["format"], man["set_id"], man["company_id"], man["recovery_basis"]) == (
        "TFAI-READABLE-COPY-1", sid, a.cid, False)
    assert man["set_manifest_sha256"] == q["verification"]["manifest_sha256"]
    assert files["README.md"].startswith(b"# READABLE COPY\n") and b"never restored" in files["README.md"]
    assert json.loads(files["company.json"]) == {
        "company_id": a.cid, "legal_name": legal_name(rr, "RRA"), "workspace_state": "ACTIVE",
        "created_at": json.loads(files["company.json"])["created_at"]}
    # every row of the company that the snapshot counted, and nothing of another company
    snap = q["snapshot"]["tables"]
    for t, n in man["tables"].items():
        rows = [json.loads(x) for x in files[f"tables/{t}.jsonl"].decode().splitlines()]
        assert len(rows) == n and all(r["company_id"] == a.cid for r in rows), t
        assert snap[t]["rows"] == n, t
    held = {t for t, v in snap.items() if v["rows"]}
    # the R0 export rule: the company and its invitations are company.json and members.json; a table whose columns
    # the product role cannot read is named as not in the copy
    assert held - set(man["tables"]) <= {"tfai_company", "tfai_invitation"} | set(
        man["not_in_this_copy"]["tables_of_other_scope_or_class"]), held - set(man["tables"])
    assert man["rows"] == sum(man["tables"].values()) > 0
    # no secret: no token or password hash, no sentinel; confirmations and activations are marked non-executable
    blob = b"\n".join(files.values()).decode()
    assert "token_sha256" not in blob and "pbkdf2_sha256$" not in blob
    assert src.sql("SELECT value FROM tfai_secret_sentinel")[0][0] not in blob
    for t in recover.NON_EXECUTABLE:
        for x in files.get(f"tables/{t}.jsonl", b"").decode().splitlines():
            assert json.loads(x)["non_executable"] is True
    # the folder listing names the copy; the set beside it still reads as a set
    listed = [e for e in recover.list_sets(rr["root"]) if e.get("state") == "READABLE_COPY"]
    assert listed == [{"name": name, "state": "READABLE_COPY", "set_id": sid, "company_id": a.cid, "bytes": len(data),
                       "sha256": fsha(data)}]
    assert recover.read_set(rr["root"], sid)["set_id"] == sid
    # the request shows it, and the reset log's VERIFIED step records it
    shown = {k: copy[k] for k in ("file", "location", "sha256", "bytes", "tables", "rows")}
    st = rr["web"]["RRA"].signin().call("reset_status", company_id=a.cid)
    assert st["requests"][0]["readable_copy"] == shown
    assert src.sql("SELECT detail -> 'readable_copy' FROM tfai_reset_log WHERE request_id = %s AND step = 'VERIFIED'",
                   [rid]) == [(shown,)]
    # then the reset is confirmed (its Daily Log entry: test_each_request_that_ends_queues_one_daily_log_entry)
    p = preview(rr, "RRA", rid)
    r = confirm(rr, "RRA", rid, p)
    assert r["ok"] and r["outcome"] == "CONFIRMED", r
    rr["A"] = rid


@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_k3_takes_the_verification_only_as_a_complete_record_with_the_readable_copy_of_the_request(rr):
    b = rr["books"]["RRB"]
    rid = request(rr, "RRB")
    sid = night(rr)["set_id"]
    out = rr["tmp"] / "rrb-record.json"
    # the plain verify-company (no request) writes no copy; its record is otherwise a clean, equal restore
    res = recover_cli(rr["src"], "verify-company", "--folder", rr["root"], "--set", sid, "--key-file", rr["key"].secret,
                      "--company", b.cid, "--out", out, target=fresh(rr, "rrb1"))
    assert res.returncode == 0, res.stderr
    rec = json.loads(out.read_text(encoding="utf-8"))
    assert "readable_copy" not in rec and rec["result"] == "VERIFIED"
    assert not (rr["root"] / recover.FOLDER / f"{sid}.{b.cid}{recover.COPY_SUFFIX}").exists()
    other = rr["books"]["RRC"].cid
    good = {"format": "TFAI-READABLE-COPY-1", "file": f"{sid}.{b.cid}.readable.zip", "sha256": "a" * 64, "bytes": 10,
            "set_id": sid, "company_id": b.cid, "tables": 1, "rows": 1, "location": "TFAI-Backups/x"}
    for copy in (None, "copy", {**good, "company_id": other, "file": f"{sid}.{other}.readable.zip"},
                 {**good, "set_id": rr["first_set"], "file": f"{rr['first_set']}.{b.cid}.readable.zip"},
                 {**good, "file": f"../{sid}.{b.cid}.readable.zip"}, {**good, "format": "TFAI-EXPORT-1"},
                 {**good, "sha256": "A" * 64}, {**good, "sha256": None}, {**good, "bytes": "10"}, {**good, "bytes": 0}):
        r = k3_verify(rr, rid, rec if copy is None else {**rec, "readable_copy": copy})
        assert (r["ok"], r["code"], r["file"]) == (False, "E-RESET-VERIFY-COPY", good["file"]), (copy, r)
    assert row(rr, rid)["state"] == "BACKED_UP"
    assert steps(rr, rid) == ["REQUESTED", "BACKED_UP"]
    # W9A2-REV-001: a record that is not complete is refused and the request waits for the Operator's record. Each
    # variant carries a good copy, so only the record itself can refuse it: no checks, made-up checks, a missing or extra
    # read-back check, a check that is not true or false, no target, no preparation, a restore section that is not the
    # restore the record reports, no result
    full = {**rec, "readable_copy": good}
    names = sorted(rec["checks"])
    assert len(names) == 13 and all(v is True for v in rec["checks"].values())
    variants = [("checks", {}), ("checks", {"anything": True}), ("checks", [True] * 13), ("checks", None),
                ("checks", {**rec["checks"], "anything": True})]
    variants += [("checks", {k: True for k in names if k != gone}) for gone in names]
    variants += [("checks", {**rec["checks"], names[0]: v}) for v in ("true", 1, None, {})]
    variants += [("target", None), ("target", {**rec["target"], "attempt_no": "1"}),
                 ("target", {**rec["target"], "database": ""}), ("target", {**rec["target"], "instance_epoch": "x"}),
                 ("target", {k: v for k, v in rec["target"].items() if k != "database"}),
                 ("target", {**rec["target"], "instance_epoch":
                             rr["src"].sql("SELECT instance_epoch::text FROM tfai_instance")[0][0]}),
                 ("prepared", None), ("restore", None), ("restore", {**rec["restore"], "data_sha256": "b" * 64}),
                 ("restore", {**rec["restore"], "set_id": rr["first_set"]}),
                 ("restore", {**rec["restore"], "format": "TFAI-BACKUP-2"}),
                 ("restore", {**rec["restore"], "company_digests": {**rec["company_digests"], other: {}}}),
                 ("result", None), ("result", "PASSED")]
    for key, value in variants:
        bad = {k: v for k, v in full.items() if k != key} if value is None else {**full, key: value}
        r = k3_verify(rr, rid, bad)
        assert (r["ok"], r["code"]) == (False, "E-RESET-VERIFY-RECORD"), (key, value, r)
    assert row(rr, rid)["state"] == "BACKED_UP"
    assert steps(rr, rid) == ["REQUESTED", "BACKED_UP"]
    assert rr["src"].sql("SELECT restore_verified_at FROM tfai_bk.backup_set WHERE set_id = %s", [sid]) == [(None,)]
    p = rr["web"]["RRB"].signin().call("reset_preview", company_id=b.cid, request_id=rid)
    assert (p["ok"], p["code"]) == (False, "E-RESET-NOT-VERIFIED"), p
    r = rr["web"]["RRB"].call("reset_confirm", company_id=b.cid, request_id=rid, set_id=sid, preview_sha256="a" * 64,
                              typed_name=legal_name(rr, "RRB"), confirm=True)
    assert r["ok"] is False and row(rr, rid)["state"] == "BACKED_UP", r
    # a record that is not a clean restore still ends the request, whatever it says about the copy
    # (tests/test_wp09a_reset.py); the record of the Operator's command with the copy verifies it
    res = verify(rr, rid, fresh(rr, "rrb2"))
    assert res.returncode == 0, res.stderr
    assert row(rr, rid)["state"] == "VERIFIED"
    r = rr["web"]["RRB"].signin().call("reset_cancel", company_id=b.cid, request_id=rid)
    assert r["ok"], r
    rr["B"] = rid


# ------------------------------------------------------------------------------- the Daily Log entries (step 7)
@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_each_request_that_ends_queues_one_daily_log_entry(rr):
    src = rr["src"]
    # an overdue request (no backup within 24 hours) and a deletion, besides the reset and the cancellation above
    rid_c = request(rr, "RRC")
    later(rr, row(rr, rid_c)["requested_at"], hours=25)
    try:
        assert write_ok(rr, "RRC")["ok"] is True  # the next writer ends the overdue request first
    finally:
        clock(rr)
    assert row(rr, rid_c)["state"] == "ABORTED_BACKUP_UNVERIFIED"
    rid_d, sid_d = verified(rr, "RRD", "DELETE", "rrd1")
    name_d = legal_name(rr, "RRD")
    r = confirm(rr, "RRD", rid_d, preview(rr, "RRD", rid_d))
    assert r["ok"] and r["company_state"] == "DELETED", r
    rr["C"], rr["D"] = rid_c, rid_d
    expect = {rr["A"]: "done (CONFIRMED)", rr["B"]: "cancelled (CANCELLED)",
              rid_c: "stopped, the backup was not verified in time or did not verify (ABORTED_BACKUP_UNVERIFIED)",
              rid_d: "done (CONFIRMED)"}
    for rid, outcome in expect.items():
        q = row(rr, rid)
        [(no, log_no, entry, digest, appended, user, company)] = entry_of(rr, rid)
        assert closing_log_no(rr, rid) == [(log_no,)]  # one entry, for the log row that ended the request
        assert (digest, appended, user, company) == (fsha(entry.encode()), None, q["user_id"], q["subject_company"])
        lines = entry.split("\n")
        assert lines[0].endswith(f'of the company "{q["legal_name"]}" ({q["subject_company"]}), scope COMPANY: {outcome}.')
        assert lines[1].startswith(f"Request {rid}, made ") and lines[1].endswith(f"by user {q['user_id']}.")
        assert lines[-1] == "The reset log in TaxFinanceAI keeps every step of this request."
        if q["set_id"]:
            assert f"Backup set {q['set_id']}, Google Drive TFAI-Backups/{q['set_id']}/" in entry
        else:
            assert "No backup set was made for it." in lines
    a_entry = entry_of(rr, rr["A"])[0][2]
    a = row(rr, rr["A"])
    copy = a["verification"]["readable_copy"]
    assert f"Restore verification record SHA-256 {a['verification_sha256']}, verified " in a_entry
    assert f"Readable copy Google Drive TFAI-Backups/{copy['file']}, SHA-256 {copy['sha256']}." in a_entry
    assert f"Cleared {a['detail']['cleared_total']} rows (" in a_entry and a_entry.split("\n")[-2].endswith(
        "the company and the user's access stay, as a new empty company.")
    assert "Nothing was cleared. E-RESET-BACKUP-TIMEOUT" in entry_of(rr, rid_c)[0][2]
    assert "Nothing was cleared." in entry_of(rr, rr["B"])[0][2]
    d_entry = entry_of(rr, rid_d)[0][2]
    assert f'"{name_d}"' in d_entry and "the company is deleted and kept only as a tombstone." in d_entry
    # no request that is still open has an entry; the queue holds exactly these four
    assert src.sql("SELECT count(*) FROM tfai_daily_log_queue") == [(4,)]
    # the request shows its entry (waiting)
    st = rr["web"]["RRB"].signin().call("reset_status", company_id=rr["books"]["RRB"].cid)
    b_no = entry_of(rr, rr["B"])[0][0]
    assert st["requests"][0]["daily_log"]["entry_no"] == b_no and "appended_at" not in st["requests"][0]["daily_log"]


@pytest.mark.req("OPS-015")
def test_the_daily_log_queue_is_append_only_even_for_the_table_owner(rr):
    src = rr["src"]
    with psycopg.connect(src.migrator_dsn(), autocommit=True) as c:
        for stmt in ("UPDATE tfai_daily_log_queue SET entry = 'x', entry_sha256 = encode(sha256('x'), 'hex')",
                     "UPDATE tfai_daily_log_queue SET appended_at = now()", "DELETE FROM tfai_daily_log_queue",
                     "TRUNCATE tfai_daily_log_queue"):
            with pytest.raises(psycopg.Error) as e:
                c.execute(stmt)
            assert "E-DAILY-LOG-APPEND-ONLY" in str(e.value), stmt
    # the backup layer may set the acknowledgement once and nothing else
    with psycopg.connect(src.super_url(), autocommit=False) as c:
        c.execute("SET ROLE tfai_bk_owner")
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            c.execute("UPDATE tfai_daily_log_queue SET entry = 'x'")
        c.rollback()
    assert src.sql("SELECT count(*) FROM tfai_daily_log_queue WHERE appended_at IS NULL") == [(4,)]


@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-009")
def test_the_backup_agent_appends_each_entry_once_and_acknowledges_it(rr):
    src, agent = rr["src"], rr["agent"]
    doc = LocalDailyLog(rr["tmp"] / "daily-log.txt")
    head = ["TaxFinanceAI Daily Log", "2026-12-17: an earlier entry written by the Owner."]
    doc.append(head)
    queue = src.sql("SELECT entry_no, entry, entry_sha256 FROM tfai_daily_log_queue ORDER BY entry_no")
    marker = lambda no, d: f"[TFAI reset log, Daily Log entry {no}, {d[:16]}]"  # noqa: E731
    # a run that stops after its second append, before acknowledging it
    with pytest.raises(AgentError) as e:
        agent.daily_log(doc, lose_ack_after=2)
    assert str(e.value).startswith("E-AGENT-INTERRUPTED")
    acked = src.sql("SELECT entry_no FROM tfai_daily_log_queue WHERE appended_at IS NOT NULL ORDER BY entry_no")
    assert acked == [(queue[0][0],)]
    # the next run finds the second by its marker, appends the rest and acknowledges all
    res = agent.daily_log(doc)
    nos = [q[0] for q in queue]
    assert res == {"appended": nos[2:], "already": [nos[1]], "acknowledged": [(n, "APPENDED") for n in nos[1:]],
                   "pending": 0}
    want = head + [x for no, entry, d in queue for x in (marker(no, d), *entry.split("\n"))]
    assert doc.text().splitlines() == want
    assert src.sql("SELECT count(*) FROM tfai_daily_log_queue WHERE appended_at IS NULL OR appended_by <> %s::uuid",
                   [rr["agent_id"]]) == [(0,)]
    assert agent.daily_log(doc) == {"appended": [], "already": [], "acknowledged": [], "pending": 0}
    # the acknowledgement: once, only of the exact text, of an entry that exists
    no, _, d = queue[0]
    assert agent.k3("agent_daily_log_ack", {"entry_no": no, "entry_sha256": d})["outcome"] == "ALREADY_APPENDED"
    for body, code in (({"entry_no": no, "entry_sha256": "0" * 64}, "E-DAILY-LOG-MISMATCH"),
                       ({"entry_no": 999999, "entry_sha256": d}, "E-DAILY-LOG-UNKNOWN"),
                       ({"entry_no": no, "entry_sha256": d.upper()}, "E-AGENT-MALFORMED"),
                       ({"entry_no": str(no), "entry_sha256": d}, "E-AGENT-MALFORMED"),
                       ({"entry_no": no}, "E-AGENT-MALFORMED"),
                       ({"entry_no": no, "entry_sha256": d, "appended_at": "2026-12-17"}, "E-AGENT-MALFORMED"),
                       ):
        with pytest.raises(AgentError) as e:
            agent.k3("agent_daily_log_ack", body)
        assert str(e.value).split(":")[0] == code, body
    for body in ({"limit": 0}, {"limit": 51}, {"limit": "5"}, {"limit": 2.5}, {}, {"limit": 5, "since": 1}):
        with pytest.raises(AgentError) as e:
            agent.k3("agent_daily_log_next", body)
        assert str(e.value).split(":")[0] == "E-AGENT-MALFORMED", body
    assert agent.k3("agent_daily_log_next", {"limit": 50}) == {"entries": [], "pending": 0}
    refused_runs = src.sql("SELECT detail ->> 'code' FROM tfai_bk.backup_run WHERE outcome = 'REFUSED' "
                           "AND detail ->> 'method' LIKE 'agent_daily_log_%%' ORDER BY run_no")
    assert refused_runs == [("E-DAILY-LOG-MISMATCH",), ("E-DAILY-LOG-UNKNOWN",)]
    # a revoked agent reads and acknowledges nothing
    code = register_agent(src, "k4-records-revoked")
    src.manage("tfai_bk", "agent-revoke", "--agent", sig.parse_code(code).agent_id)
    gone = Agent(bk_login(src), code, rr["root"], binding_of(src))
    with pytest.raises(AgentError) as e:
        gone.k3("agent_daily_log_next", {"limit": 5})
    assert str(e.value).split(":")[0] == "E-AGENT-REVOKED"
    # the request shows its entry as appended
    st = rr["web"]["RRB"].signin().call("reset_status", company_id=rr["books"]["RRB"].cid)
    assert st["requests"][0]["daily_log"]["appended_at"]


# ------------------------------------------------------------------------------ the status view (FU-11 item 0)
@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-009")
def test_the_status_shows_the_backup_sets_and_the_users_own_reset_log(rr):
    src = rr["src"]
    a, d = rr["books"]["RRA"], rr["books"]["RRD"]
    st = rr["web"]["RRA"].signin().call("backup_status")
    assert st["ok"], st
    sets = src.sql("SELECT set_id::text, state FROM tfai_bk.backup_set ORDER BY created_at DESC, set_id")
    assert [(s["set_id"], s["state"]) for s in st["sets"]] == sets
    for s in st["sets"]:
        assert s["drive_location"] == f"TFAI-Backups/{s['set_id']}/" and re.fullmatch(r"[0-9a-f]{64}", s["manifest_sha256"])
        # a pruned set always shows when its pruning was authorized (W9A1-REV-001: authorize, trash, then record)
        assert "pruned_at" not in s or "prune_authorized_at" in s
    verified_sets = {r[0] for r in src.sql("SELECT set_id::text FROM tfai_reset_request WHERE verified_at IS NOT NULL")}
    assert {s["set_id"] for s in st["sets"] if s.get("restore_verified_at")} == verified_sets
    # the reset log of the user's own requests only, newest first, with its Daily Log entries
    log = st["reset_log"]
    assert {x["company_id"] for x in log} == {a.cid}
    assert [x["step"] for x in reversed(log)] == steps(rr, rr["A"])
    assert [x["log_no"] for x in log] == sorted((x["log_no"] for x in log), reverse=True)
    assert [(e["request_id"], bool(e.get("appended_at"))) for e in st["daily_log"]["entries"]] == [(rr["A"], True)]
    assert st["daily_log"]["entries"][0]["entry"] == entry_of(rr, rr["A"])[0][2]
    assert (st["daily_log"]["pending"], st["daily_log"]["appended"]) == (0, 1)
    # the deleted company's log stays with its user; a user who does not administer the installation sees no backup set
    st = rr["web"]["RRD"].signin().call("backup_status")
    assert st["ok"], st
    assert {x["company_id"] for x in st["reset_log"]} == {d.cid} and st["reset_log"][0]["step"] == "CONFIRMED"
    assert st["reset_log"][0]["detail"]["company_state"] == "DELETED"
    assert [e["request_id"] for e in st["daily_log"]["entries"]] == [rr["D"]]
    assert (st["sets"], st["sets_shown"]) == ([], False) and rr["web"]["RRB"].signin().call("backup_status")["sets"] == []
    # the tool takes no parameter of its own; the view is the user's whatever company is selected
    assert rr["web"]["RRA"].call("backup_status", since="2026-12-01") == {"ok": False, "code": "E-PARAM-UNKNOWN",
                                                                          "param": "since"}
    mine = rr["web"]["RRA"].call("backup_status")
    assert rr["web"]["RRA"].call("backup_status", company_id=a.cid)["reset_log"] == mine["reset_log"]


# ----------------------------------------------------------------------------------------- the S12 pages
@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-016")
@pytest.mark.req("UI-017")
def test_the_s12_pages_walk_a_reset_through_the_worker(rr):
    src, e = rr["src"], rr["books"]["RRE"]
    rules = json.loads((WORKER.parent / "proposals" / "rules" / "tfai_field_rules.json").read_text(encoding="utf-8"))
    rules = rules["rules"]
    msg = lambda rid: esc(f"{rid}: {rules[rid]['message']}")  # noqa: E731
    tok = app_session(rr, "RRE")
    home, form, script = pages(rr, {"path": "/app/", "token": tok}, {"path": f"/app/c/{e.cid}/reset", "token": tok},
                               {"path": "/app/assets/reset.js"})
    assert re.search(rf'<a [^>]*href="/app/c/{e.cid}/reset"[^>]*>.*?Reset, archive or delete</a>', home["body"])
    assert form["status"] == 200 and "default-src 'self'" in form["csp"]
    assert '<script type="module" src="/app/assets/reset.js"></script>' in form["body"]
    assert script["status"] == 200 and script["type"].startswith("text/javascript")
    assert "reset-confirm" in script["body"] and '"F-133"' in script["body"]
    # UI-017: every input of S12 that takes a value names its R1a rule; the scope is fixed to COMPANY (OPS-016)
    req_fields = fields(form["body"], "reset-request")
    named = {f[1]: f for f in req_fields if f[1] and f[1] not in ("csrf", "page_year")}  # page_year: the switch of the page, no value of the request
    assert {n: f[3] for n, f in named.items()} == {"company_id": "F-132", "scope": "F-131", "action": "F-130"}
    assert (named["scope"][2], named["scope"][4]) == ("hidden", "COMPANY")
    assert re.findall(r'<option value="([A-Z]+)">', form["body"]) == ["RESET", "ARCHIVE", "DELETE"]
    assert "INSTALLATION" not in form["body"]
    # the server refuses what the page cannot send, by rule, before anything changes
    old = app_session(rr, "RRE", age_minutes=6)
    base = {"company_id": e.cid, "scope": "COMPANY", "action": "RESET"}
    bad = pages(rr, *[{"path": "/app/reset/request", "method": "POST", "token": t, "form": {**base, **f}}
                      for t, f in ((tok, {"action": "WIPE"}), (tok, {"scope": "INSTALLATION"}), (old, {}),
                                   (tok, {"csrf": "0" * 64}))],
                {"path": "/app/reset/request", "method": "POST", "token": tok, "form": base,
                 "headers": {"origin": "https://attacker.example", "sec-fetch-site": "cross-site"}})
    assert [b["status"] for b in bad] == [409, 409, 409, 403, 403]
    assert msg("F-130") in bad[0]["body"] and msg("F-131") in bad[1]["body"]
    assert "This step needs a sign-in of the last five minutes." in bad[2]["body"]
    assert '<a href="/app/signin">Sign in again</a>' in bad[2]["body"]
    assert src.sql("SELECT count(*) FROM tfai_reset_request WHERE subject_company = %s", [e.cid]) == [(0,)]
    # step 1: the request
    r = page(rr, tok, "/app/reset/request", **base)
    assert (r["status"], "Request started" in r["body"]) == (200, True), r["body"]
    rid = src.sql("SELECT request_id::text FROM tfai_reset_request WHERE subject_company = %s", [e.cid])[0][0]
    open_page = page(rr, tok, f"/app/c/{e.cid}/reset")["body"]
    assert "Open request" in open_page and "<dd>waiting for the nightly backup</dd>" in open_page
    assert 'id="reset-request"' not in open_page and 'action="/app/reset/cancel"' in open_page
    assert 'action="/app/reset/preview"' not in open_page
    # steps 2 and 3: the night and the Operator's restore verification
    sid = night(rr)["set_id"]
    assert verify(rr, rid, fresh(rr, "rre1")).returncode == 0
    ready = page(rr, tok, f"/app/c/{e.cid}/reset")["body"]
    q = row(rr, rid)
    assert 'action="/app/reset/preview"' in ready and q["verification"]["readable_copy"]["file"] in ready
    assert "<dd>the backup is verified; waiting for your second confirmation</dd>" in ready
    # step 4: the preview and the confirmation form
    pv = page(rr, tok, "/app/reset/preview", company_id=e.cid, request_id=rid)
    assert pv["status"] == 200, pv["body"]
    q = row(rr, rid)
    conf = fields(pv["body"], "reset-confirm")
    named = {f[1]: f for f in conf if f[1] and f[1] not in ("csrf", "page_year")}
    assert {n: (f[2], f[3], f[4]) for n, f in named.items()} == {
        "company_id": ("hidden", "F-132", e.cid), "request_id": ("hidden", None, rid), "set_id": ("hidden", None, sid),
        "preview_sha256": ("hidden", None, q["preview_sha256"]), "typed_name": ("text", "F-133", ""),
        "confirm": (None, "F-134", "true")}
    assert all(f[3] in S12_RULES for f in conf if f[3])
    assert f"Rows that will be cleared: <strong>{q['preview']['clears_total']}</strong>" in pv["body"]
    # step 5: the second confirmation, refused by rule, then done
    name = legal_name(rr, "RRE")
    good = {"company_id": e.cid, "request_id": rid, "set_id": sid, "preview_sha256": q["preview_sha256"],
            "typed_name": name, "confirm": "true"}
    no_confirm = {k: v for k, v in good.items() if k != "confirm"}
    bad = pages(rr, *[{"path": "/app/reset/confirm", "method": "POST", "token": t, "form": f}
                      for t, f in ((tok, {**good, "typed_name": name.upper()}), (tok, no_confirm), (old, good))])
    assert [b["status"] for b in bad] == [409, 409, 409]
    assert "what you typed is not exactly the text asked for" in bad[0]["body"]
    assert msg("F-134") in bad[1]["body"] and '<a href="/app/signin">Sign in again</a>' in bad[1]["body"]
    assert "This step needs a sign-in of the last five minutes." in bad[2]["body"]
    assert row(rr, rid)["state"] == "VERIFIED"
    done = page(rr, tok, "/app/reset/confirm", **good)
    assert done["status"] == 200, done["body"]
    q = row(rr, rid)
    assert q["state"] == "CONFIRMED"
    assert f"The reset is done: {q['detail']['cleared_total']} rows cleared." in done["body"]
    assert "The reset log keeps every step of the request." in done["body"]
    # the status page: the sets, for the administrator, the reset log and the Daily Log entry, escaped
    sets = lambda body: body.split("<h2>Backups</h2>")[1].split("<h2>Reset log</h2>")[0]  # noqa: E731
    assert sets(page(rr, tok, "/app/status")["body"]) == "<p>The backups cover the whole installation. The administrator can view them.</p>"
    src.manage("tfai_installation", "--administrator", e.owner["email"])
    status = page(rr, tok, "/app/status")["body"]
    assert f"<td>{sid}</td>" in sets(status)
    assert f"<pre>{esc(entry_of(rr, rid)[0][2])}</pre>" in status and "0 appended, 1 waiting." in status


@pytest.mark.req("OPS-015")
@pytest.mark.req("UI-017")
def test_an_archived_company_is_listed_on_request_and_offers_only_its_deletion(rr):
    src, c = rr["src"], rr["books"]["RRC"]
    # set by the test as the database superuser (triggers off), as a confirmed archive would leave it
    with psycopg.connect(src.super_url(), autocommit=True) as conn:
        conn.execute("SET session_replication_role = replica")
        conn.execute("UPDATE tfai_company SET archived_at = now() WHERE id = %s", [c.cid])
    tok = app_session(rr, "RRC")
    home, shown, form = pages(rr, {"path": "/app/", "token": tok}, {"path": "/app/?archived=1", "token": tok},
                              {"path": f"/app/c/{c.cid}/reset", "token": tok})
    name = esc(legal_name(rr, "RRC"))
    assert name not in home["body"] and '<a href="/app/?archived=1">Show archived companies</a>' in home["body"]
    assert (f'<li><span translate="no">{name}</span> <small>archived, read-only</small> <a href="/app/c/{c.cid}/reset">Reset, archive or delete</a></li>'
            in shown["body"]) and "Hide archived companies" in shown["body"]
    assert "<strong>Archived:</strong>" in form["body"]
    assert re.findall(r'<option value="([A-Z]+)">', form["body"]) == ["DELETE"]


# ---------------------------------------------------------------------------------------- K4 (Apps Script)
@pytest.fixture(scope="module")
def rk(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-records-k4")
    inst = Inst("rk", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-rk"), "--password-file", str(pw))
    a = Books(inst, "RKA")
    web = Web(inst, a.owner)
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-daily-log")
    for _ in range(3):  # three cancelled requests: three Daily Log entries
        r = web.signin().call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY")
        assert r["ok"], r
        assert web.call("reset_cancel", company_id=a.cid, request_id=r["request"]["request_id"])["ok"]
    out = tmp / "k4-daily-log.json"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "agent_id": sig.parse_code(code).agent_id, "backup_dsn": _uri(bk_login(inst)),
               "migrator_dsn": _uri(inst.migrator_dsn()), "entries": 3, "out": str(out)}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4_FIXTURE=json.dumps(fixture)), "out": out,
           "agent_id": fixture["agent_id"]}
    key.close()


@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-009")
def test_k4_appends_the_daily_log_entries_once_against_k2_and_k3(rk):
    inst = rk["inst"]
    res = run_node(rk["env"], "test/k4_daily_log.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {K4_NODE_TESTS}" in res, res[-3000:]
    doc = json.loads(rk["out"].read_text(encoding="utf-8"))["document"]
    queue = inst.sql("SELECT entry_no, entry, entry_sha256, appended_by::text FROM tfai_daily_log_queue ORDER BY entry_no")
    assert len(queue) == 3 and all(q[3] == rk["agent_id"] for q in queue)
    for no, entry, d, _ in queue:
        m = f"[TFAI reset log, Daily Log entry {no}, {d[:16]}]"
        i = doc.index(m)
        assert doc.count(m) == 1 and doc[i + 1:i + 1 + len(entry.split("\n"))] == entry.split("\n")
    # the Daily Log's refusals and K4's nights: no Daily Log call was refused
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_run WHERE outcome = 'REFUSED'") == [(0,)]


# ----------------------------------------------------------------------------------------- the script itself
K4 = WORKER.parent / "agent" / "k4" / "backup.js"


def _functions(src):
    out, names = {}, [(m.start(), m.group(1)) for m in re.finditer(r"^function (\w+)\(", src, re.M)]
    for i, (pos, name) in enumerate(names):
        out[name] = src[pos:names[i + 1][0] if i + 1 < len(names) else len(src)]
    return out


@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_k4_only_appends_to_the_daily_log_and_only_after_its_hash_check():
    src = K4.read_text(encoding="utf-8")
    fns = _functions(src)
    assert [n for n, b in fns.items() if "DocumentApp" in b] == ["dailyLog_"]
    body = fns["dailyLog_"]
    # the Docs calls it makes: open, read the text, append paragraphs, save; nothing that edits or removes text
    assert sorted(set(re.findall(r"\.(\w+)\(", body)) & {
        "openById", "getBody", "getText", "appendParagraph", "saveAndClose", "setText", "clear", "removeChild",
        "replaceText", "deleteText", "editAsText", "insertParagraph", "removeFromParent", "setAttributes"}) == [
        "appendParagraph", "getBody", "getText", "openById", "saveAndClose"]
    assert body.index("E-DAILY-LOG-MISMATCH") < body.index("appendParagraph(")
    assert body.index("saveAndClose()") < body.index("'agent_daily_log_ack'")
    # the document id comes from the Script Properties only; it is never logged or recorded
    assert "TFAI_DAILY_LOG_DOC" in body and not re.search(r"['\"][A-Za-z0-9_-]{25,}['\"]", src)
    assert "docId" not in fns["record_"] and "out.doc" not in body
