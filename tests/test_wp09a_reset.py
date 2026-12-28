"""WP-09a part 2, increment D1: the reset, archive and deletion request of one company up to its second confirmation
(FSD 1.0 FU-33 (b) steps 1 to 5 and the stale check of step 6; OPS-015 negatives (1) to (7); OPS-016 scope; NFR-013 (3)
basis kept; TFAI-BDR-S3-001 §§3, 4 and 11). These are the gate G part 2 tests, recorded at commit 223926b before any
clearing code; since increment D2 the confirmed reset of company A also clears it (step 6: tests/test_wp09a_reset_execute.py
holds the execution tests), and the confirmation test here checks that outcome.

A synthetic source instance (tests/b19_world.py) with three companies, a synthetic OpenPGP key generated per run, the
local K4 stand-in through the tfai_backup login, and the web app as its SQL client (a bound synthetic Google identity
and web sessions opened through tfai_web_session_open, as the Worker does). Fresh installations of the same release are
the restore targets, each used once. The test clock (tfai_clock_override) moves the request deadlines; the sign-in age
is the session's real creation time, moved back in the database. Synthetic data only."""
import hashlib
import json
import secrets
import threading
import time
import uuid

import psycopg
import pytest

from operations.bk_local_agent import Agent, AgentError
from .b19_world import BANK_MAP, Books, Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent
from .test_wp09a_recover import copy_set, fresh, recover_cli, refused

OPEN = ("REQUESTED", "BACKED_UP", "VERIFIED")


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


class Web:
    """The web app of one user (the Worker is the trusted SQL client): a bound synthetic Google identity, a session
    opened through tfai_web_session_open and tool calls through tfai_web_call."""

    def __init__(self, inst, user):
        self.i, self.sub, self.token = inst, f"google-reset-{secrets.token_hex(6)}", None
        inst.sql("SELECT tfai_op_identity_bind(%s::jsonb)",
                 [json.dumps({"email": user["email"], "subject_sha256": sha(self.sub), "bound_by": "operator"})])
        b = inst.sql("SELECT tfai_op_instance_binding()")[0][0]
        self.binding = json.dumps({"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"],
                                   "schema_head_min": b["schema_head"], "schema_head_max": b["schema_head"],
                                   "deploy_epoch": b["deploy_epoch"], "data_class": b["data_class"]})

    def app(self, conn, sql, *args):
        return conn.execute(sql, [self.binding, *args]).fetchone()[0]

    def signin(self, age_minutes=0):
        """A new session; ``age_minutes`` moves its sign-in time back (FU-33 step 1, F-134: at most five minutes)."""
        token = secrets.token_hex(16)
        with psycopg.connect(self.i.app_dsn(), autocommit=True) as c:
            r = self.app(c, "SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", sha(self.sub), sha(token),
                         sha("csrf" + token))
        assert r["ok"], r
        if age_minutes:
            self.i.sql("UPDATE tfai_web_session SET created_at = created_at - make_interval(mins => %s) "
                       "WHERE token_sha256 = %s", [age_minutes, sha(token)])
        self.token = token
        return self

    def call(self, tool, conn=None, **inp):
        sql = "SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)"
        if conn is not None:
            return self.app(conn, sql, sha(self.token), tool, json.dumps(inp, default=str))
        with psycopg.connect(self.i.app_dsn(), autocommit=True) as c:
            return self.app(c, sql, sha(self.token), tool, json.dumps(inp, default=str))


@pytest.fixture(scope="module")
def rz(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-reset")
    src = Inst("rz", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-rz"), "--password-file", str(pw))
    books = {n: Books(src, n) for n in ("RZA", "RZB", "RZC")}
    web = {n: Web(src, b.owner) for n, b in books.items()}
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    root = tmp / "drive"
    agent = Agent(bk_login(src), register_agent(src, "k4-reset"), root, binding_of(src), batch=50)
    first = agent.run_cycle()  # a night before any request
    assert first["outcome"] == "MATERIALIZED"
    w = {"src": src, "tmp": tmp, "books": books, "web": web, "key": key, "root": root, "agent": agent,
         "first_set": first["set_id"]}
    yield w
    src.sql("DELETE FROM tfai_clock_override")
    key.close()


# ------------------------------------------------------------------------------------------------------ helpers
def row(w, rid):
    return w["src"].sql("SELECT to_jsonb(q) FROM tfai_reset_request q WHERE request_id = %s", [rid])[0][0]


def steps(w, rid):
    return [r[0] for r in w["src"].sql("SELECT step FROM tfai_reset_log WHERE request_id = %s ORDER BY log_no", [rid])]


def clock(w, at=None):
    if at is None:
        w["src"].sql("DELETE FROM tfai_clock_override")
    else:
        w["src"].sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s::timestamptz) "
                     "ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at", [at])


def later(w, ts, hours=0, minutes=0):
    """``ts`` (a request timestamp as JSON text) moved on, as the test clock."""
    clock(w, w["src"].sql("SELECT %s::timestamptz + make_interval(hours => %s, mins => %s)", [ts, hours, minutes])[0][0])


def request(w, n, action="RESET"):
    r = w["web"][n].signin().call("reset_request", company_id=w["books"][n].cid, action=action, scope="COMPANY")
    assert r["ok"] and r["request"]["state"] == "REQUESTED", r
    return r["request"]["request_id"]


def night(w, **fault):
    return w["agent"].run_cycle(**fault)


def verify(w, rid, target=None, *extra, folder=None, key=None):
    return recover_cli(w["src"], "verify-company", "--folder", folder or w["root"], "--key-file",
                       key or w["key"].secret, "--reset-request", rid, *extra, target=target)


def write_ok(w, n):
    """An ordinary writer of the company (a statement mapping) through the call contract."""
    b = w["books"][n]
    return w["src"].call(b.owner, "mapping_create", company_id=b.cid, kind="STATEMENT", spec=BANK_MAP)


def legal_name(w, n):
    return w["src"].sql("SELECT legal_name FROM tfai_company WHERE id = %s", [w["books"][n].cid])[0][0]


def wait_for_lock(w, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        if w["src"].sql("SELECT count(*) FROM pg_stat_activity WHERE datname = %s AND wait_event_type = 'Lock'",
                        [w["src"].db])[0][0]:
            return
        time.sleep(0.05)
    raise AssertionError("no call waited for the company lock")


class Bg(threading.Thread):
    def __init__(self, fn):
        super().__init__(daemon=True)
        self.fn, self.res, self.exc = fn, None, None

    def run(self):
        try:
            self.res = self.fn()
        except Exception as exc:  # reported by the test
            self.exc = exc


# ------------------------------------------------------------------------------- step 1: who may ask, for what
@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-016")
def test_a_request_needs_the_web_app_a_recent_sign_in_company_scope_and_a_backup_3_basis(rz):
    src, a, web = rz["src"], rz["books"]["RZA"], rz["web"]["RZA"]
    # the reset tools answer the web app only; a local or MCP call (no web session) is refused, the status is read
    assert src.code(a.owner, "reset_request", company_id=a.cid, action="RESET", scope="COMPANY") == "E-RESET-WEB-ONLY"
    assert src.ok(a.owner, "reset_status", company_id=a.cid)["frozen"] is False
    assert src.sql("SELECT tfai_call_signin_at(%s::jsonb)", [json.dumps({"kind": "MCP", "user_id": str(a.owner["id"])})]
                   ) == [("",)]
    # OPS-015 (6), OPS-016: installation scope is refused in any session, before anything else is read
    for scope in ("INSTALLATION", "ALL", None):
        r = src.call(a.owner, "reset_request", company_id=a.cid, action="DELETE", scope=scope)
        assert (r["ok"], r["code"], r.get("rule")) == (False, "E-FIELD-RULE", "F-131"), r
    web.signin()
    r = web.call("reset_request", company_id=a.cid, action="DELETE", scope="INSTALLATION")
    assert (r["ok"], r["code"], r.get("rule")) == (False, "E-FIELD-RULE", "F-131"), r
    r = web.call("reset_request", company_id=a.cid, action="WIPE", scope="COMPANY")
    assert (r["code"], r.get("rule")) == ("E-FIELD-RULE", "F-130"), r
    assert web.call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY", capacity="ALL") == {
        "ok": False, "code": "E-PARAM-UNKNOWN", "param": "capacity"}
    # OPS-015 (5): the recovery basis is a TFAI-BACKUP-3 set, never an R0 ZIP export or a TFAI-BACKUP-2 archive
    for basis in ("ZIP", "TFAI-BACKUP-2"):
        r = web.call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY", basis=basis)
        assert (r["ok"], r["code"], r.get("field")) == (False, "E-BK-FORMAT", "basis"), r
    # OPS-015 (1): a sign-in older than five minutes
    web.signin(age_minutes=6)
    r = web.call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY", basis="TFAI-BACKUP-3")
    assert (r["ok"], r["code"]) == (False, "E-SIGNIN-RECENT"), r
    # no reset without a nightly backup channel: an active key and an active agent with backup authority
    web.signin()
    held = [i for (i,) in src.sql("UPDATE tfai_agent SET backup_authority = false WHERE backup_authority RETURNING id::text")]
    try:
        r = web.call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY", basis="TFAI-BACKUP-3")
    finally:
        src.sql("UPDATE tfai_agent SET backup_authority = true WHERE id = ANY (%s::uuid[])", [held])
    assert held
    assert (r["ok"], r["code"]) == (False, "E-RESET-NO-BACKUP"), r
    # nothing was recorded; every refusal is audited
    assert src.sql("SELECT count(*) FROM tfai_reset_request") == [(0,)]
    codes = [c for (c,) in src.sql("SELECT detail->>'code' FROM tfai_audit_event WHERE company_id = %s "
                                   "AND action = 'DENY_RESET_REQUEST' ORDER BY id", [a.cid])]
    assert codes == ["E-RESET-WEB-ONLY"] + ["E-FIELD-RULE"] * 5 + ["E-PARAM-UNKNOWN", "E-BK-FORMAT", "E-BK-FORMAT",
                                                                  "E-SIGNIN-RECENT", "E-RESET-NO-BACKUP"]


# ------------------------------------------------------------------------------------- step 1: the company freezes
@pytest.mark.req("OPS-015")
def test_a_request_freezes_the_company_for_every_other_writer_until_it_ends(rz):
    src, a, b, web = rz["src"], rz["books"]["RZA"], rz["books"]["RZB"], rz["web"]["RZA"]
    rid = request(rz, "RZA")
    assert row(rz, rid)["subject_company"] == a.cid and row(rz, rid)["legal_name"] == legal_name(rz, "RZA")
    st = web.call("reset_status", company_id=a.cid)
    assert st["frozen"] is True and [q["state"] for q in st["requests"]] == ["REQUESTED"] and st["requests"][0]["backup_due"]
    # every other writer of the company is refused (one that locks the company itself as well); reads go on
    assert write_ok(rz, "RZA") == {"ok": False, "code": "E-COMPANY-FROZEN"}
    assert src.code(a.owner, "export_open", company_id=a.cid) == "E-COMPANY-FROZEN"
    assert web.call("settings_submit", company_id=a.cid, base_version_no=1, content={})["code"] == "E-COMPANY-FROZEN"
    assert src.ok(a.owner, "account_list", company_id=a.cid)["accounts"]
    assert web.call("settings_get", company_id=a.cid)["ok"] is True
    # other companies are not frozen; one open request per company
    assert write_ok(rz, "RZB")["ok"] is True
    assert web.signin().call("reset_request", company_id=a.cid, action="DELETE", scope="COMPANY")["code"] == "E-RESET-OPEN"
    # the user cancels: the company takes writes again
    r = web.call("reset_cancel", company_id=a.cid, request_id=rid)
    assert r["ok"] and r["request"]["state"] == "CANCELLED", r
    assert write_ok(rz, "RZA")["ok"] is True
    assert web.call("reset_cancel", company_id=a.cid, request_id=rid)["code"] == "E-RESET-CLOSED"
    # another company's request is not found from this company
    assert web.call("reset_cancel", company_id=a.cid, request_id=str(uuid.uuid4()))["code"] == "E-NOT-FOUND"
    assert steps(rz, rid) == ["REQUESTED", "CANCELLED"]
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'DENY_MAPPING_CREATE' "
                   "AND detail->>'code' = 'E-COMPANY-FROZEN'", [a.cid]) == [(1,)]


@pytest.mark.req("OPS-015")
def test_the_request_and_the_company_writers_are_ordered_by_the_company_lock(rz):
    src, a, web = rz["src"], rz["books"]["RZA"], rz["web"]["RZA"]
    # a request not yet committed holds the company row: a writer waits, then sees the request and is refused
    with psycopg.connect(src.app_dsn()) as conn:
        r = web.signin().call("reset_request", conn=conn, company_id=a.cid, action="RESET", scope="COMPANY")
        assert r["ok"], r
        bg = Bg(lambda: write_ok(rz, "RZA"))
        bg.start()
        wait_for_lock(rz)
        conn.commit()
    bg.join(30)
    assert bg.exc is None and bg.res == {"ok": False, "code": "E-COMPANY-FROZEN"}, (bg.exc, bg.res)
    assert web.call("reset_cancel", company_id=a.cid, request_id=r["request"]["request_id"])["ok"]
    # a writer in flight holds the company row: the request waits for it, then freezes the company
    with psycopg.connect(src.app_dsn()) as conn:
        got = conn.execute("SELECT tfai_api_call('mapping_create', %s::jsonb, %s::jsonb)",
                           [json.dumps(src.cred(a.owner)), json.dumps({"company_id": a.cid, "kind": "STATEMENT",
                                                                     "spec": BANK_MAP})]).fetchone()[0]
        assert got["ok"], got
        web.signin()
        bg = Bg(lambda: web.call("reset_request", company_id=a.cid, action="RESET", scope="COMPANY"))
        bg.start()
        wait_for_lock(rz)
        conn.commit()
    bg.join(30)
    assert bg.exc is None and bg.res["ok"] and bg.res["request"]["state"] == "REQUESTED", (bg.exc, bg.res)
    rz["A"] = bg.res["request"]["request_id"]
    assert write_ok(rz, "RZA")["code"] == "E-COMPANY-FROZEN"


# ------------------------------------------------------------------------- steps 2 to 5: the request of company A
@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_the_night_records_the_snapshot_and_the_operator_verifies_the_restore(rz):
    src, a, web, rid = rz["src"], rz["books"]["RZA"], rz["web"]["RZA"], rz["A"]
    res = night(rz)
    assert res["outcome"] == "MATERIALIZED"  # a waiting request disables the skip rule
    q = row(rz, rid)
    sid = res["set_id"]
    assert q["state"] == "BACKED_UP" and q["set_id"] == sid
    s = src.sql("SELECT state, last_audit_id, manifest FROM tfai_bk.backup_set WHERE set_id = %s", [sid])[0]
    assert s[0] == "COMPLETE" and q["audit_max_id"] == s[1]
    # FU-33 step 2: every company table with its row count and content hash, under the set's snapshot
    assert set(q["snapshot"]["tables"]) <= set(s[2]["tables"]) and q["snapshot"]["tables"]["tfai_company"]["rows"] == 1
    assert q["snapshot_sha256"] == sha(src.sql("SELECT snapshot::text FROM tfai_reset_request WHERE request_id = %s",
                                               [rid])[0][0])
    assert src.sql("SELECT tfai_bk.reset_stale(%s)", [rid]) == [([],)]
    # before the verification there is nothing to preview or confirm
    web.signin()
    assert web.call("reset_preview", company_id=a.cid, request_id=rid)["code"] == "E-RESET-NOT-VERIFIED"
    assert web.call("reset_confirm", company_id=a.cid, request_id=rid, set_id=sid, preview_sha256="0" * 64,
                    typed_name=legal_name(rz, "RZA"), confirm=True)["code"] == "E-RESET-NOT-VERIFIED"
    # FU-33 step 3: the Operator restores the set into a fresh isolated database and submits the record
    t1 = fresh(rz, "rzt1")
    out = rz["tmp"] / "verification-a.json"
    res = verify(rz, rid, t1, "--out", out)
    assert res.returncode == 0, res.stderr
    lines = res.stdout.splitlines()
    assert lines[0] == "COMPANY_RESTORE_VERIFIED" and lines[2] == "RESET_VERIFY"
    rec = json.loads(out.read_text())
    assert rec["set_id"] == sid and list(rec["company_digests"]) == [a.cid]
    got = out_json(res)
    # increment D3: the record also names the readable copy written beside the set (tests/test_wp09a_reset_records.py)
    copy = {k: rec["readable_copy"][k] for k in ("file", "location", "sha256", "bytes", "tables", "rows")}
    assert got == {"ok": True, "state": "VERIFIED", "set_id": sid, "request_id": rid,
                   "verification_sha256": row(rz, rid)["verification_sha256"], "readable_copy": copy}
    q = row(rz, rid)
    assert q["state"] == "VERIFIED" and q["verification"] == rec
    assert src.sql("SELECT restore_verified_at IS NOT NULL FROM tfai_bk.backup_set WHERE set_id = %s", [sid]) == [(True,)]
    keep = {k["set_id"]: k["classes"] for k in src.sql("SELECT tfai_bk.retention()")[0][0]["keep"]}
    assert "RESET_BASIS" in keep[sid] and "NEWEST_RESTORE_VERIFIED" in keep[sid]
    rz["A_set"], rz["A_record"] = sid, out
    # the request is verified once: a second submission is refused
    assert refused(verify(rz, rid, None)).startswith("E-RESET-STATE: the request is VERIFIED")


@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-016")
def test_the_second_confirmation_is_bound_to_the_name_set_preview_and_a_recent_sign_in(rz):
    src, a, web, rid, sid = rz["src"], rz["books"]["RZA"], rz["web"]["RZA"], rz["A"], rz["A_set"]
    web.signin()
    p = web.call("reset_preview", company_id=a.cid, request_id=rid)
    assert p["ok"], p
    v, snap = p["preview"], row(rz, rid)["snapshot"]
    assert (v["action"], v["scope"], v["set_id"], v["drive_location"]) == ("RESET", "COMPANY", sid, f"TFAI-Backups/{sid}/")
    assert v["clears_records"] is True and v["removes_company"] is False and v["drive_originals"] == "KEPT"
    assert {t["table"]: t["rows"] for t in v["tables"]} == {k: t["rows"] for k, t in snap["tables"].items()}
    assert v["total_rows"] == sum(t["rows"] for t in snap["tables"].values()) == sum(v["classes"].values())
    assert p["preview_sha256"] == row(rz, rid)["preview_sha256"]
    name = legal_name(rz, "RZA")
    base = {"company_id": a.cid, "request_id": rid, "set_id": sid, "preview_sha256": p["preview_sha256"],
            "typed_name": name, "confirm": True}

    def confirm(**change):
        return web.call("reset_confirm", **{**base, **change})

    # OPS-015 (3): the legal name typed exactly; the bound set and preview; the final confirmation
    r = confirm(typed_name=name.lower())
    assert (r["code"], r.get("rule")) == ("E-RESET-NAME-MISMATCH", "F-133"), r
    r = confirm(typed_name=name.replace(" ", "  "))
    assert (r["code"], r.get("rule")) == ("E-FIELD-RULE", "F-133"), r
    assert (confirm(preview_sha256="0" * 64)["code"], confirm(preview_sha256="0" * 64).get("field")) == (
        "E-RESET-PREVIEW-CHANGED", "preview_sha256")
    assert confirm(set_id=rz["first_set"])["code"] == "E-RESET-BINDING"
    r = confirm(confirm=False)
    assert (r["code"], r.get("rule")) == ("E-FIELD-RULE", "F-134"), r
    # OPS-015 (1) at the confirmation (F-134 "Sign in again to confirm")
    web.signin(age_minutes=6)
    assert confirm()["code"] == "E-SIGNIN-RECENT"
    # OPS-015 (3): an expired confirmation (15 minutes after the preview)
    web.signin()
    later(rz, row(rz, rid)["preview_at"], minutes=16)
    try:
        assert confirm()["code"] == "E-RESET-CONFIRM-EXPIRED"
    finally:
        clock(rz)
    assert row(rz, rid)["state"] == "VERIFIED"
    # a new preview replaces the old one: the old hash no longer confirms
    p2 = web.call("reset_preview", company_id=a.cid, request_id=rid)
    assert p2["ok"] and p2["preview_sha256"] != p["preview_sha256"]
    assert confirm()["code"] == "E-RESET-PREVIEW-CHANGED"
    r = confirm(preview_sha256=p2["preview_sha256"])
    assert r["ok"] is True, r
    assert (r["outcome"], r["action"], r["cleared"], r["company_state"]) == ("CONFIRMED", "RESET", True, "ACTIVE"), r
    q = row(rz, rid)
    assert q["state"] == "CONFIRMED" and q["closed_at"] and q["detail"]["cleared"] is True
    # step 6 (increment D2): exactly the snapshot's rows are cleared; the company and its access stay, and it takes
    # writes again as a new, empty company
    assert r["cleared_rows"] == {k: t["rows"] for k, t in snap["tables"].items()
                                 if k not in ("tfai_company", "tfai_membership", "tfai_client", "tfai_client_use", "tfai_client_share",
                                              "tfai_company_holder", "tfai_holder_offer", "tfai_platform_access", "tfai_platform_view", "tfai_store")}
    assert src.sql("SELECT count(*) FROM tfai_account WHERE company_id = %s", [a.cid]) == [(0,)]
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND id <= %s",
                   [a.cid, q["audit_max_id"]]) == [(0,)]
    assert write_ok(rz, "RZA")["ok"] is True
    assert confirm(preview_sha256=p2["preview_sha256"])["code"] == "E-RESET-CLOSED"
    # FU-33 step 7: every step in the append-only log, with the set, its Drive location and the record hashes
    assert steps(rz, rid) == ["REQUESTED", "BACKED_UP", "VERIFIED", "PREVIEWED", "PREVIEWED", "CONFIRMED"]
    m_sha = src.sql("SELECT manifest_sha256 FROM tfai_bk.backup_set WHERE set_id = %s", [sid])[0][0]
    logged = src.sql("SELECT step, set_id::text, drive_location, manifest_sha256, verification_sha256, scope, user_id "
                     "FROM tfai_reset_log WHERE request_id = %s ORDER BY log_no", [rid])
    assert all(x[5] == "COMPANY" and x[6] == a.owner["id"] for x in logged)
    assert [x[1:3] for x in logged[1:]] == [(sid, f"TFAI-Backups/{sid}/")] * 5
    assert {x[3:5] for x in logged[2:]} == {(m_sha, q["verification_sha256"])}
    # the company's audit events after the snapshot (this request's own trail) stay; the request itself is logged
    audit = [r[0] for r in src.sql("SELECT action FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'RESET_%%' "
                                   "ORDER BY id", [a.cid])]
    assert audit == ["RESET_PREVIEWED", "RESET_PREVIEWED", "RESET_CONFIRMED"]
    assert src.sql("SELECT actor_kind FROM tfai_audit_event WHERE action = 'RESET_VERIFY' AND subject_ref = %s",
                   [f"reset_request:{rid}"]) == [("OPERATOR",)]


@pytest.mark.req("OPS-015")
def test_the_reset_log_is_append_only_even_for_the_table_owner(rz):
    with psycopg.connect(rz["src"].migrator_dsn(), autocommit=True) as c:
        for stmt in ("UPDATE tfai_reset_log SET step = 'CANCELLED'", "DELETE FROM tfai_reset_log",
                     "TRUNCATE tfai_reset_log"):
            with pytest.raises(psycopg.Error, match="E-RESET-LOG-APPEND-ONLY"):
                c.execute(stmt)
    assert rz["src"].sql("SELECT count(*) FROM tfai_reset_log WHERE request_id = %s", [rz["A"]]) == [(6,)]


# ------------------------------------------------------------------------------- OPS-015 (4): data after the snapshot
@pytest.mark.req("OPS-015")
def test_data_changed_after_the_snapshot_ends_the_request_stale(rz):
    src, b, web = rz["src"], rz["books"]["RZB"], rz["web"]["RZB"]
    rid = request(rz, "RZB", action="ARCHIVE")
    sid = night(rz)["set_id"]
    assert row(rz, rid)["state"] == "BACKED_UP"
    res = verify(rz, rid, fresh(rz, "rzt2"))
    assert res.returncode == 0, res.stderr
    p = web.signin().call("reset_preview", company_id=b.cid, request_id=rid)
    assert p["preview"]["clears_records"] is False and p["preview"]["removes_company"] is False  # an archive
    # a change that did not come through the frozen call contract (an Operator or a direct database write)
    src.sql("UPDATE tfai_account SET display_name = 'Chequing changed' WHERE company_id = %s", [b.cid])
    r = web.call("reset_confirm", company_id=b.cid, request_id=rid, set_id=sid, preview_sha256=p["preview_sha256"],
                 typed_name=legal_name(rz, "RZB"), confirm=True)
    assert (r["ok"], r["code"], r["tables"]) == (False, "E-RESET-STALE-BACKUP", ["tfai_account"]), r
    q = row(rz, rid)
    assert q["state"] == "ABORTED_STALE" and q["detail"]["code"] == "E-RESET-STALE-BACKUP"
    assert steps(rz, rid)[-1] == "ABORTED_STALE"
    assert src.sql("SELECT detail->'tables' FROM tfai_reset_log WHERE request_id = %s AND step = 'ABORTED_STALE'",
                   [rid]) == [(["tfai_account"],)]
    assert write_ok(rz, "RZB")["ok"] is True  # no longer frozen
    # the audit rows written after the snapshot (refusals, previews, channel records) are not a change
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND id > %s", [b.cid,
                                                                                              row(rz, rid)["audit_max_id"]])[0][0] > 0


# -------------------------------------------------------------------- OPS-015 (2): backup or verification failures
@pytest.mark.req("OPS-015")
def test_a_set_without_a_recorded_table_aborts_the_request(rz):
    src = rz["src"]
    rid = request(rz, "RZC", action="DELETE")
    src.sql("UPDATE tfai_bk.table_class SET class = 'EPHEMERAL_SESSION', reason = 'synthetic coverage gap' "
            "WHERE tbl = 'tfai_account'")
    try:
        night(rz)
    finally:
        src.sql("UPDATE tfai_bk.table_class SET class = 'BUSINESS_HISTORY', reason = NULL WHERE tbl = 'tfai_account'")
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"], q["detail"]["tables"]) == ("ABORTED_BACKUP_UNVERIFIED", "E-BK-COVERAGE",
                                                                       ["tfai_account"])
    assert steps(rz, rid) == ["REQUESTED", "ABORTED_BACKUP_UNVERIFIED"]
    assert write_ok(rz, "RZC")["ok"] is True


@pytest.mark.req("OPS-015")
def test_no_backup_within_24_hours_aborts_and_the_company_takes_writes_again(rz):
    src = rz["src"]
    rid = request(rz, "RZC")
    later(rz, row(rz, rid)["requested_at"], hours=25)
    try:
        st = rz["web"]["RZC"].signin().call("reset_status", company_id=rz["books"]["RZC"].cid)
        assert st["frozen"] is True and st["requests"][0]["overdue"] is True  # the status reads, it does not end it
        assert write_ok(rz, "RZC")["ok"] is True  # the next writer ends the overdue request first
    finally:
        clock(rz)
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"]) == ("ABORTED_BACKUP_UNVERIFIED", "E-RESET-BACKUP-TIMEOUT")
    assert steps(rz, rid) == ["REQUESTED", "ABORTED_BACKUP_UNVERIFIED"]


@pytest.mark.req("OPS-015")
def test_a_drive_write_error_leaves_nothing_to_verify_and_the_request_aborts_at_its_deadline(rz):
    src, c = rz["src"], rz["books"]["RZC"]
    rid = request(rz, "RZC")
    with pytest.raises(AgentError, match="E-AGENT-INTERRUPTED"):
        night(rz, stop_after_parts=1)  # the Drive write stops after one part
    q = row(rz, rid)
    assert q["state"] == "BACKED_UP"
    assert src.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [q["set_id"]]) == [("UPLOADING",)]
    assert refused(verify(rz, rid)).startswith(f"E-RESET-SET-NOT-IN-DRIVE: the backup set {q['set_id']} is UPLOADING")
    assert row(rz, rid)["state"] == "BACKED_UP"  # an Operator attempt too early changes nothing
    later(rz, q["backed_up_at"], hours=25)
    try:
        r = rz["web"]["RZC"].signin().call("reset_preview", company_id=c.cid, request_id=rid)
        assert (r["ok"], r["code"], r["request"]["state"]) == (False, "E-RESET-CLOSED", "ABORTED_BACKUP_UNVERIFIED"), r
    finally:
        clock(rz)
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"]) == ("ABORTED_BACKUP_UNVERIFIED", "E-RESET-VERIFY-TIMEOUT")
    assert steps(rz, rid) == ["REQUESTED", "BACKED_UP", "ABORTED_BACKUP_UNVERIFIED"]
    # the next night finishes the interrupted set first (BDR §4), so the backup itself is not lost
    night(rz)
    assert src.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [q["set_id"]])[0][0] in ("COMPLETE", "RELEASED")


@pytest.mark.req("OPS-015")
def test_a_corrupted_part_or_a_wrong_private_key_aborts_the_request(rz):
    src = rz["src"]
    # a part changed in the Drive folder
    rid = request(rz, "RZC")
    sid = night(rz)["set_id"]
    root, d = copy_set({**rz, "sid": sid, "set_dir": rz["agent"].drive.folder(sid)}, "corrupt")
    part = sorted(p for p in d.iterdir() if p.name.endswith(".pgp"))[0]
    part.write_bytes(b"\0" + part.read_bytes()[1:])
    msg = refused(verify(rz, rid, None, folder=root))
    assert msg.startswith("E-RECOVER-CHECKSUM"), msg
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"], q["detail"]["by"]) == ("ABORTED_BACKUP_UNVERIFIED", "E-RECOVER-CHECKSUM",
                                                                   "OPERATOR")
    # the wrong private key
    rid = request(rz, "RZC")
    night(rz)
    other = Key(rz["tmp"] / "gnupg-other")
    try:
        msg = refused(verify(rz, rid, None, key=other.secret))
    finally:
        other.close()
    assert msg.startswith("E-RECOVER-KEY: the set is encrypted to"), msg
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"]) == ("ABORTED_BACKUP_UNVERIFIED", "E-RECOVER-KEY")
    assert steps(rz, rid) == ["REQUESTED", "BACKED_UP", "ABORTED_BACKUP_UNVERIFIED"]
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'RESET_ABORTED' AND actor_kind = 'OPERATOR'"
                   ) == [(2,)]


# ------------------------------------------------------------- OPS-015 (7): a record for another company or set
@pytest.mark.req("OPS-015")
def test_a_record_of_another_company_or_set_does_not_verify_and_a_failed_one_aborts(rz):
    src, b, c = rz["src"], rz["books"]["RZB"], rz["books"]["RZC"]
    rid = request(rz, "RZC")
    sid = night(rz)["set_id"]
    # the Operator names another company: refused before anything is read or restored
    assert refused(verify(rz, rid, None, "--company", b.cid)).startswith(
        f"E-RESET-VERIFY-COMPANY: the request is for company {c.cid}")
    assert refused(verify(rz, rid, None, "--set", rz["first_set"])).startswith("E-RESET-VERIFY-SET")
    # a clean record of the same set, verified for company B, does not verify the request of company C
    out = rz["tmp"] / "verification-b.json"
    res = recover_cli(src, "verify-company", "--folder", rz["root"], "--set", sid, "--key-file", rz["key"].secret,
                      "--company", b.cid, "--out", out, target=fresh(rz, "rzt3"))
    assert res.returncode == 0, res.stderr
    rec_b = json.loads(out.read_text())

    def submit(rec, name, request_id=rid):
        f = rz["tmp"] / name
        f.write_text(json.dumps(rec))
        return src.manage("tfai_bk", "reset-verify", "--request", request_id, "--record", str(f), check=False)

    msg = refused(submit(rec_b, "rec-b.json"))
    assert msg.startswith("E-RESET-VERIFY-COMPANY"), msg
    assert refused(submit(json.loads(rz["A_record"].read_text()), "rec-a.json")).startswith("E-RESET-VERIFY-SET")
    assert refused(submit({**rec_b, "format": "TFAI-BACKUP-2"}, "rec-fmt.json")).startswith("E-BK-FORMAT")
    assert row(rz, rid)["state"] == "BACKED_UP"  # none of these changes the request
    # a record of this set whose company does not equal the snapshot (B's digests under C's id): aborted
    forged_digests = {c.cid: rec_b["company_digests"][b.cid]}
    forged = {**rec_b, "company_digests": forged_digests, "restore": {**rec_b["restore"], "company_digests": forged_digests}}
    msg = refused(submit(forged, "rec-forged.json"))
    assert msg.startswith("E-RESET-VERIFY-MISMATCH"), msg
    q = row(rz, rid)
    assert (q["state"], q["detail"]["code"], q["detail"]["reason"]) == (
        "ABORTED_BACKUP_UNVERIFIED", "E-RESET-VERIFY-MISMATCH", "the restored company differs from the snapshot")
    assert "tfai_company" in q["detail"]["tables"]
    # a record of the right set and company whose restore check failed: aborted
    rid = request(rz, "RZC")
    sid = night(rz)["set_id"]
    q = row(rz, rid)
    digests = {c.cid: q["snapshot"]}
    failed = {**rec_b, "set_id": sid, "result": "FAILED", "checks": {**rec_b["checks"], "foreign_keys_validated": False},
              "company_digests": digests, "restore": {**rec_b["restore"], "set_id": sid, "company_digests": digests}}
    msg = refused(submit(failed, "rec-failed.json", rid))
    assert msg.startswith("E-RESET-VERIFY-MISMATCH"), msg
    q = row(rz, rid)
    assert (q["state"], q["detail"]["reason"]) == ("ABORTED_BACKUP_UNVERIFIED", "the restore was not verified")
    assert src.sql("SELECT count(*) FROM tfai_reset_request WHERE state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')") == [(0,)]


# ------------------------------------------------------------------------------------------ NFR-013 (3), retention
@pytest.mark.req("NFR-013")
def test_the_backup_of_a_confirmed_request_is_kept_by_retention(rz):
    keep = {k["set_id"]: k["classes"] for k in rz["src"].sql("SELECT tfai_bk.retention()")[0][0]["keep"]}
    assert "RESET_BASIS" in keep[rz["A_set"]]
    assert (rz["agent"].drive.folder(rz["A_set"]) / f"{rz['A_set']}.COMPLETE").is_file()


# ------------------------------------------------------------------------------------------- the migration itself
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_the_reset_log_is_empty(rz):
    src = rz["src"]
    res = src.manage("migrate", "--database", "operator", "operations", "0014_wp09a_agent", check=False)
    assert res.returncode != 0 and "E-RESET-LOG-HISTORY" in res.stdout + res.stderr
    # the WP-03 and WP-02 reverses (sources 0009 and 0008, no history here) ran first; the WP-09a reverse refused
    assert src.sql("SELECT schema_head FROM tfai_instance") == [(9,)]
    # a fresh installation goes back to schema head 8 and forward again
    t = fresh(rz, "rzmig")
    fns = ("tfai_bk.begin(uuid,integer)", "tfai_bk.retention()", "public.tfai_call_entry_app(jsonb,text,text)",
           "public.tfai_api_call(text,jsonb,jsonb)")

    def defs():
        return {f: t.sql("SELECT md5(pg_get_functiondef(%s::regprocedure))", [f])[0][0] for f in fns}

    def head(i):
        return i.sql("SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'")[0][0]

    head9 = defs()
    assert head(t) == "80"  # WP-05 and WP-04 (banking 0030 to 0003), WP-03 and WP-02 (sources 0014 to 0008) are reversed first
    for app, name in (("api", "0012_wp01_api_call"), ("operations", "0014_wp09a_agent")):
        res = t.manage("migrate", "--database", "operator", app, name, check=False)
        assert res.returncode == 0, res.stdout + res.stderr
    assert head(t) == "8"  # the installation row is written by tfai_bootstrap; the column default carries the head
    assert t.sql("SELECT count(*) FROM pg_class WHERE relname LIKE 'tfai_reset%%'") == [(0,)]
    assert t.sql("SELECT count(*) FROM pg_proc WHERE proname LIKE 'tfai\\_reset\\_%%' OR proname LIKE 'tfai\\_tool\\_reset%%' "
                 "OR proname = ANY (%s)", [["tfai_company_frozen", "tfai_ctx_signin_at", "tfai_call_signin_at",
                                            "audit_digest", "reset_digest", "digest_diff", "reset_ready", "reset_stale",
                                            "reset_backed_up", "reset_verify", "reset_record_problem", "reset_abort",
                                            "reset_execute", "tfai_company_write_block"]]) == [(0,)]
    assert t.sql("SELECT count(*) FROM tfai_tool WHERE name LIKE 'reset_%%'") == [(0,)]
    assert t.sql("SELECT count(*) FROM pg_attribute WHERE attrelid = 'tfai_tool'::regclass AND attname = 'while_frozen'"
                 ) == [(0,)]
    assert t.sql("SELECT count(*) FROM pg_attribute WHERE attrelid = 'tfai_company'::regclass AND attname = 'archived_at'"
                 ) == [(0,)]
    assert t.sql("SELECT count(*) FROM pg_trigger WHERE tgname LIKE '%%\\_no\\_delete' AND tgname <> 'tfai_source_record_no_delete' "
                 "AND tgname <> 'tfai_reset_log_no_update_delete'") == [(0,)]
    assert t.sql("SELECT has_schema_privilege('tfai_svc', 'tfai_bk', 'USAGE')") == [(False,)]
    head8 = defs()
    assert all(head8[f] != head9[f] for f in fns)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert head(t) == "80" and defs() == head9
