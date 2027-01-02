"""TFAI-DEC-R1C-001, K3: the two kinds of users (the Owner, who is the CPA, and one client per company), the acceptance of the files
of the Inbox, the to-dos of the client, the word of the CPA on an invoice, the reports of a year in two parts, and the checks of a whole
fiscal year (schema head 66). The client signs in as the Worker signs them in (tfai_web_session_open with the address Google proved)
and calls as the web app calls (tfai_web_call). The agent is signed as K4 signs. Isolated synthetic instances; synthetic data only."""
import hashlib
import hmac
import json
import secrets
import time
import uuid
from datetime import datetime, timedelta, timezone

import psycopg
import pytest

from .b19_world import Inst
from .conftest import TEST_CHANNEL_KEY, synth_email
from .h2 import MY_DRIVE, fid
from .test_wp02_intake import CSV, ag, at, bind, company, files, ok, refused, reg_body, register, request_root, report_root
from .test_wp09a_backup import binding_of, register_agent
from .test_wp12_desk import bk_login, year
from operations import bk_agent_client as sig

T0 = datetime(2026, 12, 18, 15, 0, 0, tzinfo=timezone.utc)
MAIL = "pat.example@gmail.com"  # of nobody in particular: every address here is made up


def progress(w, co, request_id, items=(), **more):
    return ag(w, "agent_intake_progress", {"company_id": co["cid"], "request_id": request_id, "items": list(items), **more}, company=co["cid"])


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def enter(w, sub, email):
    """A sign-in with Google as the Worker reports it: (the answer, the session)."""
    inst = w["inst"]
    b = inst.sql("SELECT tfai_op_instance_binding()")[0][0]
    binding = json.dumps({"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"], "schema_head_min": b["schema_head"],
                          "schema_head_max": b["schema_head"], "deploy_epoch": b["deploy_epoch"], "data_class": b["data_class"]})
    token = secrets.token_urlsafe(32)
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s, %s)", [binding, sha(sub), sha(token), sha(sha(f"csrf:{token}")), email]).fetchone()[0]
    return r, {"binding": binding, "token": sha(token), "raw": token}


def use(w, s, tool, co=None, **p):
    """One call of the web app in session ``s``."""
    body = dict(p, **({"company_id": co["cid"]} if co else {}))
    with psycopg.connect(w["inst"].app_dsn(), autocommit=True) as c:
        return c.execute("SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)", [s["binding"], s["token"], tool, json.dumps(body, default=str)]).fetchone()[0]


def did(r):
    assert r.get("ok") is True, r
    return r


def cpa(w, co, tool, **p):
    return did(w["inst"].web_call(co["owner"], tool, company_id=co["cid"], **p))


def cpa_no(w, co, tool, **p):
    r = w["inst"].web_call(co["owner"], tool, company_id=co["cid"], **p)
    assert r.get("ok") is False, (tool, r)
    return r["code"]


def clock(w, when):
    w["now"] = when
    at(w["inst"], when)


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped, request):
    tmp = tmp_path_factory.mktemp("r1c")
    inst = Inst("r1c" + ("" if request.module.__name__.endswith("test_r1c_clients") else uuid.uuid4().hex[:4]), tmp).install()  # the functions as delivered: nothing of the Inbox is accepted beforehand
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-r1c"), "--password-file", str(pw))
    w = {"inst": inst, "cred": sig.parse_code(register_agent(inst, "k4-r1c", authority=False)), "binding": binding_of(inst), "main": fid("main"), "cos": {}, "now": T0}
    clock(w, T0)
    a = w["cos"]["A"] = company(inst, "A")
    b = w["cos"]["B"] = {"name": "B", "owner": a["owner"], "roots": {}, "cid": inst.ok(a["owner"], "company_create", legal_name="CO-B Synthetic")["company_id"]}
    for co in (a, b):
        year(w, co, 2026)  # June 2026 to May 2027
        bind(w, co)
        co["home"] = fid("home")
        for role in ("INBOX", "PROCESSED"):
            rid, folder, _ = request_root(w, co, role)
            chain = [co["home"], w["main"], MY_DRIVE]
            res = ok(report_root(w, co, rid, chain))
            co["roots"][role] = {"folder_id": folder, "chain": chain, "version": res["root_version"]}
    yield w


@pytest.fixture(scope="module")
def client(cw):
    """The client of company A, signed in once."""
    a = cw["cos"]["A"]
    r = cpa(cw, a, "client_set", code="a123", gmail=MAIL, month_limit="5")
    assert (r["code"], r["gmail"], r["state"], r["linked"], r["used"], r["limit"]) == ("A123", MAIL, "ACTIVE", False, 0, 5)
    r, s = enter(cw, "google-client-a", "Pat.Example+books@gmail.com")  # the same mailbox, written another way
    did(r)
    return s


# ---------------------------------------------------------------- 1. the account of the client
def test_the_client_table_refuses_a_wrong_code_an_address_of_somebody_else_and_no_gmail(cw, client):
    a, b = cw["cos"]["A"], cw["cos"]["B"]
    for bad, code in (({"code": "1F"}, "E-CLIENT-CODE"), ({"code": "A_12"}, "E-CLIENT-CODE"), ({"code": "A123"}, "E-CLIENT-CODE-TAKEN"), ({"code": "F013", "gmail": "pat@example.com"}, "E-CLIENT-GMAIL"),
                      ({"code": "F013", "gmail": "patexample@googlemail.com"}, "E-CLIENT-GMAIL-TAKEN"), ({"code": "F013", "month_limit": "-1"}, "E-CLIENT-HOURS"), ({"month_limit": "745"}, "E-CLIENT-HOURS")):
        assert cpa_no(cw, b, "client_set", **bad) == code, bad
    # the address of the CPA is never the address of a client: they would lose their own access
    cw["inst"].sql("UPDATE auth_user SET email = 'the.cpa@gmail.com' WHERE id = %s", [a["owner"]["id"]])
    assert cpa_no(cw, b, "client_set", code="F013", gmail="thecpa@gmail.com") == "E-CLIENT-GMAIL-OWNER"
    rows = did(cw["inst"].web_call(a["owner"], "client_list"))["clients"]
    assert [(x["legal_name"], x["code"], x["used"], x["limit"]) for x in rows] == [("CO-A Synthetic", "A123", 0, 5), ("CO-B Synthetic", None, 0, None)]
    assert [c.get("code") for c in did(cw["inst"].web_call(a["owner"], "company_list"))["companies"]] == ["A123", None]


def test_the_client_sees_the_own_company_only(cw, client):
    a, b = cw["cos"]["A"], cw["cos"]["B"]
    seen = did(use(cw, client, "company_list"))["companies"]
    assert [c["company_id"] for c in seen] == [a["cid"]]
    for tool in ("inbox_list", "todo_list", "settings_get", "processed_list", "check_list", "invoice_documents", "output_list"):
        assert use(cw, client, tool, a).get("ok") is True, tool
        assert use(cw, client, tool, b)["code"] == "E-NOT-FOUND", tool


def test_every_tool_is_closed_to_the_client_unless_it_is_opened_by_name(cw, client):
    """The list itself: a new tool is closed until somebody opens it. A client changes a few things of the own company, the customers and products of its invoices among them."""
    a, inst = cw["cos"]["A"], cw["inst"]
    use_of = dict(inst.sql("SELECT name, client_use FROM tfai_tool"))
    assert sorted(n for n, u in use_of.items() if u == "WRITE") == sorted(["device_set", "inbox_recheck", "line_answer", "office_area_set", "todo_answer", "upload_begin", "upload_finish", "document_open", "message_add", "message_seen", "leave_begin", "leave_confirm", "cpa_change", "cpa_change_end",
                                                                         "catalog_set", "catalog_take", "catalog_csv_add", "catalog_csv_take", "catalog_logo_set", "sale_set", "sale_do", "settle_do"])
    assert not {"company_create", "client_list", "client_set", "decision_confirm", "requirement_list", "task_list", "reset_preview", "year_check", "year_files", "settings_submit", "office_area_decide", "year_lock_set"} & {n for n, u in use_of.items() if u != "NO"}
    wrong = []
    for name in sorted(n for n, u in use_of.items() if u == "NO"):
        for p in ({}, {"company_id": a["cid"]}):
            r = use(cw, client, name, **p)
            if r.get("ok") is not False or r["code"] not in ("E-AUTH-ROLE", "E-UNKNOWN-TOOL"):  # the second: not a tool of the web app at all
                wrong.append((name, r.get("code")))
    assert not wrong, wrong


def test_the_second_lock_holds_when_the_first_one_is_open(cw, client):
    """The body of a closed function refuses the client by itself (tfai_call_guard), even inside a call of an open tool."""
    a, inst = cw["cos"]["A"], cw["inst"]
    inst.sql("CREATE OR REPLACE FUNCTION tfai_tool_check_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS "
             "'BEGIN PERFORM public.tfai_require(''MANAGE_SETTINGS''); RETURN ''{}''; END'")
    try:
        inst.sql("UPDATE tfai_tool SET client_use = 'NO' WHERE name = 'check_list'")
        assert use(cw, client, "check_list", a)["code"] == "E-AUTH-ROLE"
    finally:
        inst.sql("UPDATE tfai_tool SET client_use = 'READ' WHERE name = 'check_list'")
        inst.sql("CREATE OR REPLACE FUNCTION tfai_tool_check_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS "
                 "'BEGIN PERFORM public.tfai_require(''IMPORT_SOURCES''); RETURN public.tfai_check_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END'")


def test_a_client_has_no_ai_connection(cw, client):
    """The MCP entry and its sign-in refuse the account of a client, whatever the tool."""
    inst = cw["inst"]
    uid, con = inst.sql("SELECT c.user_id, n.id FROM tfai_client c JOIN tfai_connection n ON n.user_id = c.user_id AND n.revoked_at IS NULL WHERE c.company_id = %s", [cw["cos"]["A"]["cid"]])[0]
    inst.sql("SELECT tfai_op_channel_key_set(%s::jsonb)", [json.dumps({"key_hex": TEST_CHANNEL_KEY})])
    ts, nonce = int(time.time()), secrets.token_hex(16)
    iuid = inst.sql("SELECT instance_uid::text FROM tfai_instance WHERE id = 1")[0][0]
    text = "|".join(["TFAI-MCP-1", iuid, "claude-client", str(uid), str(con), "company_list", str(ts), nonce])
    proof = {"client_id": "claude-client", "ts": ts, "nonce": nonce, "mac": hmac.new(bytes.fromhex(TEST_CHANNEL_KEY), text.encode(), hashlib.sha256).hexdigest()}
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_api_call_bound(%s::jsonb, 'company_list', %s::jsonb, '{}'::jsonb, %s::jsonb)",
                      [client["binding"], json.dumps({"user_id": str(uid), "connection_id": str(con)}), json.dumps(proof)]).fetchone()[0]
        assert (r["ok"], r["code"]) == (False, "E-CLIENT-NO-AI")
        r = c.execute("SELECT tfai_api_signin_bound(%s::jsonb, 'GOOGLE', %s, '')", [client["binding"], sha("google-client-a")]).fetchone()[0]
        assert (r["ok"], r["code"]) == (False, "E-CLIENT-NO-AI")


def test_the_limit_of_the_month_closes_the_door_until_the_owner_raises_it_or_the_month_ends(cw, client):
    a = cw["cos"]["A"]
    s = enter(cw, "google-client-a", MAIL)[1]
    cpa(cw, a, "client_set", month_limit="1")
    for quarter in range(4):  # signing in costs nothing, each quarter hour with a step in it counts once
        clock(cw, T0 + timedelta(minutes=15 * quarter + 1))
        did(use(cw, s, "todo_list", a))
        did(use(cw, s, "inbox_list", a))
        did(enter(cw, "google-client-a", MAIL)[0])
    r = cpa(cw, a, "client_set", month_limit="1")
    assert (float(r["used"]), r["limit"], r["refused"]) == (1.0, 1, 0)
    clock(cw, T0 + timedelta(minutes=61))
    assert use(cw, s, "todo_list", a)["code"] == "E-CLIENT-LIMIT"
    assert use(cw, s, "todo_list", a)["code"] == "E-WEB-SESSION"  # the open session has ended
    r, _ = enter(cw, "google-client-a", MAIL)
    assert (r["code"], float(r["used"]), r["limit"]) == ("E-CLIENT-LIMIT", 1.0, 1)
    assert cpa(cw, a, "client_set", month_limit="2")["refused"] == 2
    r, s = enter(cw, "google-client-a", MAIL)
    did(r)
    for quarter in range(4):
        clock(cw, T0 + timedelta(minutes=15 * quarter + 61))
        did(use(cw, s, "todo_list", a))
    clock(cw, datetime(2027, 1, 1, 4, 59, tzinfo=timezone.utc))  # still December in Toronto
    assert enter(cw, "google-client-a", MAIL)[0]["code"] == "E-CLIENT-LIMIT"
    clock(cw, datetime(2027, 1, 1, 5, 1, tzinfo=timezone.utc))
    did(enter(cw, "google-client-a", MAIL)[0])
    clock(cw, T0)
    assert cpa_no(cw, a, "client_set", month_limit="") == "E-CLIENT-HOURS"  # an empty field is refused (TFAI-DEC-NEXT-006); 0 means none
    assert cpa(cw, a, "client_set", month_limit="0")["limit"] == 0
    assert cpa(cw, a, "client_set", month_limit="744")["limit"] == 744


def test_a_stranger_and_a_client_switched_off_do_not_come_in_and_the_records_stay(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    assert enter(cw, "google-stranger", "nobody.here@gmail.com")[0]["code"] == "E-SIGNIN-UNBOUND"
    assert enter(cw, "google-stranger", "")[0]["code"] == "E-SIGNIN-UNBOUND"
    assert enter(cw, "google-stranger", MAIL)[0]["code"] == "E-CLIENT-BOUND"  # the address now belongs to another Google account
    did(enter(cw, "google-client-a", MAIL)[0])
    s = enter(cw, "google-client-a", MAIL)[1]
    files_before = inst.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a["cid"]])[0][0]
    assert cpa(cw, a, "client_set", active="false")["state"] == "DISABLED"
    assert use(cw, s, "todo_list", a)["code"] == "E-WEB-SESSION"  # at once, not at the end of the session
    assert enter(cw, "google-client-a", MAIL)[0]["code"] == "E-CLIENT-DISABLED"
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a["cid"]])[0][0] > files_before
    assert cpa(cw, a, "client_set", active="true")["state"] == "ACTIVE"
    did(enter(cw, "google-client-a", MAIL)[0])


# ---------------------------------------------------------------- 2. the Inbox
def look(w, co, *items):
    """A run of the agent over the Inbox: what it is told of each file."""
    w["inst"].call(co["owner"], "intake_request", company_id=co["cid"])
    rid = str(w["inst"].sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING')", [co["cid"]])[0][0])
    ok(ag(w, "agent_run_requests", {}, when=w["now"]))
    r = ok(progress(w, co, rid, items))
    return rid, {i["file_id"]: i for i in r["items"]}


def entry(f, name, folder="2026/10-Bank-Statement"):
    return {"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": name, "folder": folder}


def fresh(w):
    """A session of the client of company A (the clock may have ended the one before)."""
    r, s = enter(w, "google-client-a", MAIL)
    did(r)
    return s


def test_only_an_accepted_file_is_copied_and_a_changed_one_waits_again(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    f1, c1 = files(cw, a, b"date,amount\n2026-01-02,10.00\n", media=CSV)
    f2, c2 = files(cw, a, b"date,amount\n2026-02-02,20.00\n", media=CSV)
    e1, e2 = entry(f1, "january.csv"), entry(f2, "february.csv")
    rid, seen = look(cw, a, e1, e2)
    assert {i["state"] for i in seen.values()} == {"HELD"}
    assert refused(register(cw, a, reg_body(cw, a, f1, c1, name="january.csv", request_id=rid))) == "E-INTAKE-NOT-ACCEPTED"
    ok(progress(cw, a, rid, [e1, e2], run_state="DONE", folders=["2026", "2026/10-Bank-Statement", "2026/25-Tax-Form", "2026/29-CRA-Report"]))
    s = fresh(cw)
    got = did(use(cw, s, "inbox_list", a, year="2026"))
    assert got["counts"] == {"WAITING": 2, "REJECTED": 0, "CORRECTION": 0, "ACCEPTED": 0, "REMOVED": 0, "TO_COPY": 0} and got["years"] == [2026]
    assert got["folders"] == ["2026", "2026/10-Bank-Statement", "2026/25-Tax-Form", "2026/29-CRA-Report"]  # the empty ones too
    assert [(f["name"], f["folder"], f["state"]) for f in got["files"]] == [("february.csv", "2026/10-Bank-Statement", "WAITING"), ("january.csv", "2026/10-Bank-Statement", "WAITING")]
    # the client cannot decide; the CPA decides on the state that was looked at; a refusal needs its reason
    ref = lambda e: {"file_id": e["file_id"], "revision": e["revision"]}  # noqa: E731
    assert use(cw, s, "inbox_decide", a, decision="ACCEPT", files=[ref(e1)])["code"] == "E-AUTH-ROLE"
    assert cpa_no(cw, a, "inbox_decide", decision="ACCEPT", files=[{**ref(e1), "revision": "another"}]) == "E-INBOX-CHANGED"
    assert cpa_no(cw, a, "inbox_decide", decision="REJECT", files=[ref(e2)]) == "E-INPUT-TEXT"
    # "every file waiting here" means those that the page showed, as they were
    assert cpa_no(cw, a, "inbox_decide", decision="ACCEPT", all=True, files=[{**ref(e1), "revision": "another"}, {"file_id": "notthere", "revision": "1"}]) == "E-NOT-FOUND"
    assert cpa(cw, a, "inbox_decide", decision="ACCEPT", all=True, files=[ref(e1)], reason="Complete")["files"] == 1  # e2 waits as well and stays
    assert cpa_no(cw, a, "inbox_decide", decision="CORRECT", files=[ref(e2)]) == "E-INPUT-TEXT"
    cpa(cw, a, "inbox_decide", decision="CORRECT", files=[ref(e2)], reason="Page 2 is missing")
    todo = did(use(cw, s, "todo_list", a))["open"]
    assert [(t["kind"], t["title"], t["detail"], t["file_id"]) for t in todo] == [("INBOX", "Correct the file in the Inbox: february.csv", "Page 2 is missing", e2["file_id"])]
    # the next run copies the accepted file only, under its standard name
    rid, seen = look(cw, a, e1, e2)
    assert seen[e1["file_id"]]["state"] == "PENDING" and seen[e1["file_id"]]["copy_name"] == "A123_2026_10-Bank-Statement_january.csv" and seen[e2["file_id"]]["state"] == "HELD"
    assert ok(register(cw, a, reg_body(cw, a, f1, c1, name="january.csv", request_id=rid)))["outcome"] == "REGISTERED"
    # the client put a better file in the same place: it waits again, and the client asks for a new look
    f3, c3 = files(cw, a, b"date,amount\n2026-02-02,21.00\n", media=CSV, inbox_id=f2["file_id"], revision="rev-2")
    cpa(cw, a, "skill_release_activate")
    ok(progress(cw, a, rid, [e1, entry(f3, "february.csv")], run_state="DONE"))
    # the same button brings it into the database: what the system cannot read itself is one task of the CPA's AI, once
    orders = lambda: inst.sql("SELECT purpose, jsonb_array_length(pins -> 'sources') FROM tfai_work_task WHERE company_id = %s", [a["cid"]])  # noqa: E731
    assert orders() == [("Read the new files of the Processed folder into the database.", 1)]
    r = did(use(cw, s, "inbox_list", a, state="WAITING"))["files"]
    assert [(f["name"], f["changed"]) for f in r] == [("february.csv", True)]
    done = did(use(cw, s, "processed_list", a, year="2026"))["files"][0]
    assert (done["name"], done["note"]) == ("january.csv", "Complete") and done["accepted_at"]
    rid, _ = look(cw, a, e1)
    ok(progress(cw, a, rid, [e1], run_state="DONE"))
    assert len(orders()) == 1
    # company B has none of it
    assert cpa(cw, cw["cos"]["B"], "inbox_list")["files"] == []


def test_every_decision_on_a_file_is_in_the_daily_log_of_the_company(cw, client):
    a, b = cw["cos"]["A"], cw["cos"]["B"]
    text = json.dumps(cpa(cw, a, "log_list"))
    assert "january.csv" in text and "february.csv" in text and "Page 2 is missing" in text
    assert MAIL not in text and "patexample" not in text  # the address stays out of the log
    assert "january.csv" not in json.dumps(cpa(cw, b, "log_list"))


# ---------------------------------------------------------------- 2b. the invoices that arrive by e-mail
def test_the_agent_registers_each_labelled_message_once_and_never_for_another_company(cw, client):
    a, b, inst = cw["cos"]["A"], cw["cos"]["B"], cw["inst"]
    inst.call(a["owner"], "intake_request", company_id=a["cid"])
    rid = str(inst.sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING')", [a["cid"]])[0][0])
    ok(ag(cw, "agent_run_requests", {}, when=cw["now"]))
    step = lambda s, co=a, **p: ag(cw, "agent_mail", {"company_id": co["cid"], "request_id": rid, "step": s, **p}, company=co["cid"], when=cw["now"])  # noqa: E731
    r = ok(step("START"))
    assert (r["label"], r["folders"]["years"]) == ("@Corp/Invoice/A123", {}) and r["folders"]["name"] == "invoice-expense"
    assert r["account"] == inst.sql("SELECT username FROM auth_user WHERE id = %s", [a["owner"]["id"]])[0][0]
    assert ok(step("FOUND", ids=["m-1", "m-2", "m-1"]))["open"] == 2
    assert ok(step("FOUND", ids=["m-1"]))["open"] == 2
    assert ok(step("NEXT"))["messages"] == ["m-1", "m-2"] and ok(step("NEXT"))["messages"] == []  # not again within ten minutes
    done = {"id": "m-1", "received_at": "2026-03-01T15:00:00.000Z", "sender": "A\n Shop <a@shop.example>", "subject": "x" * 400, "files": ["synthMailFile01"], "skipped": 0}
    for bad in ({**done, "files": []}, {**done, "received_at": "yesterday"}, {**done, "id": "m 1"}, {**done, "skipped": -1}, {"id": "m-1"}, {"id": "m-1", "code": "no"}):
        assert refused(step("DONE", message=bad)) == "E-AGENT-MALFORMED", bad
    for bad in ({"step": "ELSE"}, {"step": "START", "ids": []}, {"step": "FOUND", "ids": ["x y"]}, {"step": "FOUND"}):
        assert refused(step(**{"s": bad.pop("step"), **bad})) == "E-AGENT-MALFORMED", bad
    assert refused(step("DONE", message={**done, "id": "m-9"})) == "E-MAIL-UNKNOWN"
    assert ok(step("DONE", message=done))["state"] == "SAVED" and ok(step("DONE", message={**done, "files": ["another"]}))["state"] == "SAVED"
    assert inst.sql("SELECT sender, length(subject), file_ids FROM tfai_mail_message WHERE message_id = 'm-1'") == [("A Shop <a@shop.example>", 200, ["synthMailFile01"])]
    assert ok(step("DONE", message={"id": "m-2", "code": "E-MAIL-FOLDER"}))["state"] == "NEW"  # the Inbox is at fault, not the message
    assert inst.sql("SELECT tries FROM tfai_mail_message WHERE message_id = 'm-2'") == [(0,)]
    s = fresh(cw)
    mail = did(use(cw, s, "inbox_list", a))["mail"]
    assert (mail["code"], mail["saved"], mail["open"]) == ("E-MAIL-FOLDER", 1, [])
    log = json.dumps(cpa(cw, a, "log_list"))
    assert "An e-mail with the label of the company was saved in the Inbox: 1 file(s)." in log and "shop.example" not in log
    # another company has its own label and none of this; its request is needed as well
    assert refused(step("START", co=b)) in ("E-NOT-FOUND", "E-INTAKE-REQUEST", "E-INTAKE-REQUEST-STATE")
    assert cpa(cw, b, "inbox_list")["mail"]["saved"] == 0
    ok(progress(cw, a, rid, run_state="DONE"))


# ---------------------------------------------------------------- 3. the to-dos
def test_a_to_do_is_answered_by_the_client_and_closed_by_the_cpa_only(cw, client):
    a, b = cw["cos"]["A"], cw["cos"]["B"]
    s = fresh(cw)
    t = cpa(cw, a, "todo_add", title="Send the lease", detail="All pages")
    other = cpa(cw, b, "todo_add", title="Of company B")
    assert use(cw, s, "todo_answer", a, todo_id=other["todo_id"], answer="DONE")["code"] == "E-NOT-FOUND"
    assert use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="DECLINED")["code"] == "E-INPUT-MISSING"
    assert use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="LATER", later_on=str(cw["now"].date()))["code"] == "E-TODO-DATE"
    later = did(use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="LATER", later_on=str(cw["now"].date() + timedelta(days=3)), note="The landlord is away"))
    assert (later["state"], later["later_on"]) == ("POSTPONED", str(cw["now"].date() + timedelta(days=3)))
    assert did(use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="DONE", note="In the Inbox"))["state"] == "ANSWERED"
    for tool, p in (("todo_close", {"todo_id": t["todo_id"], "decision": "CLOSE"}), ("todo_add", {"title": "Mine"})):
        assert use(cw, s, tool, a, **p)["code"] == "E-AUTH-ROLE"
    back = cpa(cw, a, "todo_close", todo_id=t["todo_id"], decision="BACK", note="Page 3 is missing")
    assert (back["state"], back["back_note"]) == ("OPEN", "Page 3 is missing")
    did(use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="DONE"))
    assert cpa(cw, a, "todo_close", todo_id=t["todo_id"], decision="CLOSE")["state"] == "CLOSED"
    assert use(cw, s, "todo_answer", a, todo_id=t["todo_id"], answer="DONE")["code"] == "E-TODO-CLOSED"


def desk(w, **answer):
    if answer:
        ok(ag(w, "agent_desk_ack", answer, when=w["now"]))
    return ok(ag(w, "agent_desk_next", {}, when=w["now"]))


def test_the_agent_shares_the_processed_folder_and_sends_one_reminder_for_all_new_to_dos(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    jobs = []
    for _ in range(12):
        n = desk(cw)
        for f in n["folders"]:
            ok(ag(cw, "agent_desk_ack", {"folders": [{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")}]}, when=cw["now"]))
        j = n.get("job")
        if not j:
            if not n["folders"]:
                break
            continue
        jobs.append(j)
        done = {"kind": j["kind"], "id": j["id"]} | ({"result_id": "perm-1"} if j["kind"] == "SHARE" else {})
        assert ok(ag(cw, "agent_desk_ack", {"job": done}, when=cw["now"]))
    assert [j["kind"] for j in jobs] == ["SHARE"], jobs
    assert (jobs[0]["email"], jobs[0]["folder_id"]) == (MAIL, a["roots"]["PROCESSED"]["folder_id"])
    cpa(cw, a, "todo_add", title="One more")
    clock(cw, T0 + timedelta(minutes=30))
    j = desk(cw)["job"]
    assert (j["kind"], j["email"], j["todos"]) == ("MAIL", MAIL, 2) and "february" not in json.dumps(j) and "One more" not in json.dumps(j)
    assert desk(cw, job={"kind": "MAIL", "id": j["id"]}).get("job") is None
    # another address: the old share is taken back before the new one is made
    cpa(cw, a, "client_set", gmail="kim.example@gmail.com")
    j = desk(cw)["job"]
    assert (j["kind"], j["permission_id"]) == ("UNSHARE", "perm-1")
    j = desk(cw, job={"kind": "UNSHARE", "id": j["id"]})["job"]
    assert (j["kind"], j["email"]) == ("SHARE", "kim.example@gmail.com")
    desk(cw, job={"kind": "SHARE", "id": j["id"], "code": "E-DESK-DRIVE"})
    # Drive may have made this share although only an error came back: a change of the address takes it back all the same
    cpa(cw, a, "client_set", gmail="lee.example@gmail.com")
    clock(cw, T0 + timedelta(minutes=45))
    j = desk(cw)["job"]
    assert (j["kind"], j.get("permission_id"), j["email"]) == ("UNSHARE", None, "kim.example@gmail.com")
    old = j["id"]
    k = desk(cw, job={"kind": "UNSHARE", "id": old, "code": "E-DESK-SHARE"})["job"]
    assert (k["kind"], k["email"]) == ("SHARE", "lee.example@gmail.com")
    desk(cw, job={"kind": "SHARE", "id": k["id"], "result_id": "perm-3"})
    for n in range(1, 5):  # a share that is not taken back yet is tried again, after the fifth time once a day
        clock(cw, T0 + timedelta(minutes=45 + 11 * n))
        assert desk(cw)["job"]["id"] == old
    clock(cw, T0 + timedelta(minutes=120))
    assert (desk(cw).get("job") or {}).get("id") != old
    clock(cw, T0 + timedelta(days=1, minutes=100))
    assert desk(cw)["job"]["id"] == old
    desk(cw, job={"kind": "UNSHARE", "id": old})
    clock(cw, T0 + timedelta(days=2, minutes=100))
    assert (desk(cw).get("job") or {}).get("id") != old
    assert enter(cw, "google-client-a", MAIL)[0]["ok"] is False  # the earlier person does not come in any more
    cpa(cw, a, "client_set", gmail=MAIL)
    did(enter(cw, "google-client-a", MAIL)[0])
    clock(cw, T0)
    assert inst.sql("SELECT count(*) FROM tfai_client_mail WHERE company_id = %s AND state = 'SENT'", [a["cid"]]) == [(1,)]


# ---------------------------------------------------------------- 4. the office and the year files
def test_the_client_enters_two_areas_and_the_share_is_worked_out(cw, client):
    a, s = cw["cos"]["A"], fresh(cw)
    assert use(cw, s, "office_area_set", a, business_area="300", total_area="200", unit="SQFT")["code"] == "E-OFFICE-AREA"
    assert use(cw, s, "office_area_set", a, business_area="12,5", total_area="200", unit="SQFT")["code"] == "E-INPUT-NUMBER"
    share = lambda: cw["inst"].sql("SELECT tfai_cost_setting_on(%s, 'OFFICE', '2027-06-01') ->> 'share'", [a["cid"]])  # noqa: E731
    r = did(use(cw, s, "office_area_set", a, business_area="150", total_area="1200", unit="SQFT", fiscal_year=2026, note="Measured again"))
    assert (r["state"], share()) == ("WAITING", [(None,)])  # nothing is worked out before the CPA said yes
    assert use(cw, s, "office_area_decide", a, area_id=r["area_id"], decision="CONFIRM")["code"] == "E-AUTH-ROLE"
    assert cpa_no(cw, a, "office_area_decide", area_id=r["area_id"], decision="REJECT") == "E-INPUT-TEXT"
    assert cpa(cw, a, "office_area_decide", area_id=r["area_id"], decision="REJECT", note="The plan says 1,250")["state"] == "REJECTED"
    assert [t["detail"] for t in did(use(cw, s, "todo_list", a))["open"] if t["kind"] == "OFFICE"] == ["The plan says 1,250"]
    r = did(use(cw, s, "office_area_set", a, business_area="150", total_area="1250", unit="SQFT", fiscal_year=2026))
    assert [t for t in did(use(cw, s, "todo_list", a))["open"] if t["kind"] == "OFFICE"] == []
    r = cpa(cw, a, "office_area_decide", area_id=r["area_id"], decision="CORRECT", business_area="156.25", total_area="1250", unit="SQFT", note="By the plan")
    assert (r["state"], share()) == ("CONFIRMED", [("12.5",)])
    assert cpa_no(cw, a, "office_area_decide", area_id=r["area_id"], decision="CONFIRM") == "E-NOT-FOUND"
    assert cw["inst"].sql("SELECT folder, state FROM tfai_output WHERE company_id = %s AND report = 'OFFICE_AREAS'", [a["cid"]]) == [("30-Processed/2026/Office", "REQUESTED")]
    assert use(cw, s, "office_set", a)["code"] == "E-AUTH-ROLE"
    # the folder is made inside the registered folder Processed, which itself is never made
    for _ in range(12):
        n = desk(cw)
        assert "30-Processed" not in [f["path"] for f in n["folders"]]
        for f in n["folders"]:
            if f["path"] == "30-Processed/2026":
                assert f["parent_id"] == a["roots"]["PROCESSED"]["folder_id"]
            ok(ag(cw, "agent_desk_ack", {"folders": [{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")}]}, when=cw["now"]))
        if not n["folders"]:
            break
    assert (n["output"] or {}).get("path") == "30-Processed/2026/Office"


def test_company_reports_and_tax_forms_are_ordered_by_two_separate_commands(cw, client):
    a = cw["cos"]["A"]
    assert cpa_no(cw, a, "year_files", fiscal_year=2026) == "E-INPUT"
    assert use(cw, fresh(cw), "year_files", a, fiscal_year=2026, part="TAX")["code"] == "E-AUTH-ROLE"
    own = {r["report"] for r in cpa(cw, a, "year_files", fiscal_year=2026, part="REPORTS")["reports"]}
    tax = {r["report"] for r in cpa(cw, a, "year_files", fiscal_year=2026, part="TAX")["reports"]}
    assert "T2_DRAFT" in tax and "TRIAL_BALANCE" in tax and own and not own & tax


# ---------------------------------------------------------------- 5. the checks of a year
def test_the_checks_of_a_year_are_kept_with_their_day_and_only_the_cpa_runs_them(cw, client):
    a, s = cw["cos"]["A"], fresh(cw)
    assert use(cw, s, "year_check", a, what="PAYROLL", fiscal_year=2026)["code"] == "E-AUTH-ROLE"
    assert cpa_no(cw, a, "year_check", what="BANK", fiscal_year=2026) == "E-INPUT"
    assert cpa_no(cw, a, "year_check", what="PAYROLL", fiscal_year=2031) in ("E-OUTPUT-YEAR", "E-NOT-FOUND")
    for what in ("INVOICES", "LEDGER", "PAYROLL", "CRA"):
        r = cpa(cw, a, "year_check", what=what, fiscal_year=2026)
        assert (r["what"], r["fiscal_year"], r["compared"], r["items"]) == (what, 2026, 0, []), r
    got = did(use(cw, s, "check_list", a, what="CRA", fiscal_year=2026))
    assert got["check"]["gaps"] == [{"code": "NO_FILED_RETURN", "year": 2026}, {"code": "NO_ASSESSMENT", "year": 2026}] and len(got["checks"]) == 1
    assert cpa(cw, cw["cos"]["B"], "check_list")["check"] is None


def test_a_year_is_locked_only_after_the_return_is_filed_and_the_notice_is_reviewed(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    clock(cw, datetime(2028, 9, 1, 15, 0, tzinfo=timezone.utc))
    s = fresh(cw)
    try:
        assert use(cw, s, "year_lock_set", a, act="LOCK", fiscal_year=2026)["code"] == "E-AUTH-ROLE"
        assert cpa_no(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026) == "E-LOCK-NOT-FILED"
        row = lambda kind, **v: cpa(cw, a, "register_set", entries=[{"kind": kind, "values": v}])  # noqa: E731
        row("RETURN", type="T2", year="2026", state="FILED_BY_CPA", filed="2028-05-01")
        assert cpa_no(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026) == "E-LOCK-NO-NOTICE"
        end = str(inst.sql("SELECT end_date FROM tfai_fiscal_period WHERE company_id = %s AND extract(year FROM end_date) = 2027 AND status <> 'WITHDRAWN'", [a["cid"]])[0][0])
        cpa(cw, a, "year_check", what="CRA", fiscal_year=2026)  # before the notice: no review of it
        clock(cw, datetime(2028, 9, 1, 16, 0, tzinfo=timezone.utc))
        row("CRA", account="INCOME_TAX", what="ASSESSMENT", day="2028-08-20", amount="0.00", period_end=end)
        assert cpa_no(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026) == "E-LOCK-NOT-REVIEWED"
        clock(cw, datetime(2028, 9, 1, 17, 0, tzinfo=timezone.utc))
        cpa(cw, a, "year_check", what="CRA", fiscal_year=2026)
        assert cpa_no(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026) == "E-INPUT-TEXT"  # no line of the return was compared: the CPA says why the year can be locked
        got = cpa(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026, note="Compared on paper")
        assert (got["locked"], got["ready"], got["history"][0]["act"]) == (True, True, "LOCK")
        # nothing of the year is added or changed any more, whoever asks; what the CRA sends later is still recorded
        s = fresh(cw)
        assert use(cw, s, "office_area_set", a, business_area="1", total_area="2", unit="SQM", fiscal_year=2026)["code"] == "E-YEAR-LOCKED"
        assert cpa_no(cw, a, "office_area_set", business_area="1", total_area="2", unit="SQM", fiscal_year=2026) == "E-YEAR-LOCKED"
        paid = lambda day: {"entries": [{"kind": "DIVIDEND", "values": {"declared": day, "recipient": "Pat Example", "amount": "10.00"}}]}  # noqa: E731
        assert cpa_no(cw, a, "register_set", **paid("2027-05-31")) == "E-YEAR-LOCKED"
        cpa(cw, a, "register_set", **paid("2027-06-01"))  # the first day of the next year
        row("CRA", account="INCOME_TAX", what="REASSESSMENT", day="2028-08-30", amount="5.00", period_end=end)
        assert cpa_no(cw, a, "year_lock_set", act="LOCK", fiscal_year=2026) == "E-YEAR-LOCKED"
        assert cpa_no(cw, a, "year_lock_set", act="UNLOCK", fiscal_year=2026) == "E-INPUT-TEXT"
        assert cpa(cw, a, "year_lock_set", act="UNLOCK", fiscal_year=2026, note="Reassessed by the CRA")["locked"] is False
        cpa(cw, a, "office_area_set", business_area="1", total_area="2", unit="SQM", fiscal_year=2026)
        assert "Reassessed by the CRA" in json.dumps(cpa(cw, a, "log_list"))
        assert [x["act"] for x in did(use(cw, fresh(cw), "year_lock_list", a, fiscal_year=2026))["years"][0]["history"]] == ["UNLOCK", "LOCK"]
    finally:
        clock(cw, T0)


# ---------------------------------------------------------------- 6. notifications on the user's own devices
def push(w, report=None):
    """What the Worker asks for before it sends, on the login of the backup module."""
    with psycopg.connect(bk_login(w["inst"]), autocommit=True) as c:
        r = c.execute("SELECT tfai_bk.push_step(%s::jsonb, %s::jsonb)", [json.dumps(w["binding"]), None if report is None else json.dumps(report)]).fetchone()[0]
    return did(r).get("due")


def test_a_device_is_told_once_of_each_piece_of_news_and_only_its_own_user(cw, client):
    a, s, now = cw["cos"]["A"], fresh(cw), cw["now"]
    mine, theirs = "https://fcm.googleapis.com/fcm/send/synthetic-cpa", "https://web.push.apple.com/synthetic-client"
    for bad in ("https://example.com/push", "http://fcm.googleapis.com/x", "https://fcm.googleapis.com.example.com/x", "https://10.0.0.1/x", ""):
        assert use(cw, s, "device_set", endpoint=bad, on="true")["code"] == "E-PUSH-ADDRESS", bad
    clock(cw, now + timedelta(hours=1))
    assert did(cw["inst"].web_call(a["owner"], "device_set", endpoint=mine, on="true"))["devices"] == 1
    assert did(use(cw, s, "device_set", endpoint=theirs, on="true"))["on"] is True
    assert push(cw) == []  # what was there before is no news
    clock(cw, now + timedelta(hours=2))
    todo = cpa(cw, a, "todo_add", title="Send the bank statement of March")["todo_id"]
    due = push(cw)
    assert [d["endpoint"] for d in due] == [theirs] and push(cw) == []
    push(cw, [{"id": due[0]["id"], "result": "FAILED"}])
    clock(cw, now + timedelta(hours=2, minutes=2))
    due = push(cw)
    assert [d["endpoint"] for d in due] == [theirs]  # tried again after a failure
    push(cw, [{"id": due[0]["id"], "result": "SENT"}])
    clock(cw, now + timedelta(hours=3))
    assert push(cw) == []
    did(use(cw, s, "todo_answer", a, todo_id=todo, answer="DONE"))
    due = push(cw)
    assert [d["endpoint"] for d in due] == [mine]
    push(cw, [{"id": due[0]["id"], "result": "GONE"}])
    clock(cw, now + timedelta(hours=4))
    cpa(cw, a, "todo_close", todo_id=todo, decision="BACK", note="April is there, March is not")
    assert [d["endpoint"] for d in push(cw)] == [theirs]
    assert did(use(cw, s, "device_set", endpoint=theirs, on="false")) == {"ok": True, "on": False, "devices": 0}
    clock(cw, now)


# ---------------------------------------------------------------- 9. a client who has left; the set-up of another company
def test_nothing_is_put_into_the_inbox_of_a_person_who_is_not_the_client_any_more(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    clock(cw, T0)
    rid, folder, _ = request_root(cw, a, "INBOX")
    ok(report_root(cw, a, rid, ["SHARED_WITH_ME"], folder={"parent_count": "0"}))  # it lies in the client's own Drive
    clock(cw, datetime(2029, 1, 9, 15, 0, tzinfo=timezone.utc))
    inst.sql("INSERT INTO tfai_client_delivery (company_id, period_id, fiscal_year, ordered_at, ordered_by_id) SELECT f.company_id, f.id, 2026, now(), %s FROM tfai_fiscal_period f "
             "WHERE f.company_id = %s AND f.end_date = '2027-05-31' ON CONFLICT DO NOTHING", [a["owner"]["id"], a["cid"]])
    cpa(cw, a, "output_request", report="INFORMATION_RETURNS", fiscal_year=2026)
    for _ in range(40):  # the agent works until one report is written
        n = desk(cw)
        for f in n["folders"]:
            ok(ag(cw, "agent_desk_ack", {"folders": [{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")}]}, when=cw["now"]))
        for d in n.get("notes") or []:
            ok(ag(cw, "agent_desk_ack", {"notes": {"path": d["path"], "parent_id": d["parent_id"], "folder_id": d["doc_id"] or fid("doc"), "keys": [x["key"] for x in d["entries"]]}}, when=cw["now"]))
        o = n.get("output")
        if o:
            files = [{"format": f, "file_id": fid("out" + f.lower()), "name": f"{o['name']}.{f.lower()}", "size_bytes": 900, "sha256": hashlib.sha256(f.encode()).hexdigest(), "folder_id": o["folder_id"]} for f in o["formats"]]
            ok(ag(cw, "agent_desk_ack", {"output": {"output_id": o["output_id"], "spec_sha256": o["spec_sha256"], "totals": o["totals"], "files": files, "archived": []}}, when=cw["now"]))
        if inst.sql("SELECT count(*) FROM tfai_output WHERE company_id = %s AND state = 'WRITTEN' AND report = 'INFORMATION_RETURNS'", [a["cid"]])[0][0]:
            break
    due = lambda: inst.sql("SELECT count(*) FROM tfai_client_copies(%s)", [a["cid"]])[0][0]  # noqa: E731
    # the slips of a calendar year (limit 33 of step 3): the year that ends inside the delivered fiscal year goes with it, another year and an event of no recorded year do not
    slip = """INSERT INTO tfai_output SELECT q.* FROM tfai_output o, LATERAL jsonb_populate_record(o, jsonb_build_object('id', gen_random_uuid(), 'report', %s::text, 'fiscal_year', %s::int, 'year_name', %s::text,
                'period_id', NULL, 'folder', '40-CPA-Worksheets/' || %s::text, 'name', %s::text, 'files', jsonb_build_array(jsonb_build_object('format', 'PDF', 'file_id', %s::text, 'name', %s::text)))) q
              WHERE o.company_id = %s AND o.report = 'INFORMATION_RETURNS' AND o.state = 'WRITTEN'"""
    for report, year, file in (("T4_DRAFTS", 2026, "synthSlip2026"), ("T4_DRAFTS", 2027, "synthSlip2027"), ("GST_RETURN", 2026, "synthEvent2026")):
        inst.sql(slip, [report, year, str(year), str(year), f"{report} {year} v1", file, f"{report} {year}.pdf", a["cid"]])
    ready = inst.sql("SELECT file_id, name FROM tfai_client_copies(%s)", [a["cid"]])
    assert ("synthSlip2026", "T4_DRAFTS 2026.pdf") in ready and not {"synthSlip2027", "synthEvent2026"} & {f for f, _ in ready} and len(ready) > 1
    held = lambda: next(x for x in did(inst.web_call(a["owner"], "client_list"))["clients"] if x["company_id"] == a["cid"])["inbox_held"]  # noqa: E731
    inst.call(a["owner"], "intake_request", company_id=a["cid"])
    req = str(inst.sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING') AND scope <> 'SETUP'", [a["cid"]])[0][0])
    label = lambda: ok(ag(cw, "agent_mail", {"company_id": a["cid"], "request_id": req, "step": "START"}, company=a["cid"], when=cw["now"]))["label"]  # noqa: E731
    assert (due() > 0, held(), label()) == (True, False, "@Corp/Invoice/A123")
    cpa(cw, a, "client_set", active="false")
    assert (due(), held(), label()) == (0, True, None)
    cpa(cw, a, "client_set", active="true")
    assert (due() > 0, held()) == (True, False)
    cpa(cw, a, "client_set", gmail="next.person@gmail.com")  # another person: the folder is still that of the one before
    assert (due(), held(), label()) == (0, True, None)
    assert cpa(cw, a, "drive_root_request", root="INBOX", folder_id=folder)["state"] == "ALREADY_REGISTERED"  # the CPA says that it is the right one
    assert (due() > 0, held(), label()) == (True, False, "@Corp/Invoice/A123")
    cpa(cw, a, "client_set", gmail=MAIL)


def test_a_client_does_not_see_the_folders_that_the_set_up_offers(cw, client):
    a, inst = cw["cos"]["A"], cw["inst"]
    c = {"name": "C", "owner": a["owner"], "roots": {}, "cid": inst.ok(a["owner"], "company_create", legal_name="CO-C Synthetic")["company_id"]}
    inst.ok(a["owner"], "agent_bind", company_id=c["cid"])
    cpa(cw, c, "client_set", code="C777", gmail="cee.example@gmail.com", month_limit="744")
    cpa(cw, c, "company_setup_request")
    inst.sql("""UPDATE tfai_intake_request SET setup = '{"ask": {}, "state": "CHOOSE", "choices": [{"name": "Other Client Holdings", "folder_id": "synthOther0001"}]}' WHERE company_id = %s AND scope = 'SETUP'""", [c["cid"]])
    assert "Other Client Holdings" in json.dumps(did(inst.web_call(a["owner"], "intake_status", company_id=c["cid"])))
    r, s = enter(cw, "google-client-c", "cee.example@gmail.com")
    did(r)
    seen = did(use(cw, s, "intake_status", c))
    assert "setup" not in seen and "Other Client" not in json.dumps(seen)


def test_two_companies_never_share_a_code_and_the_label_of_their_mail(cw, client):
    from .test_wp12_k4 import settings
    a, b, inst = cw["cos"]["A"], cw["cos"]["B"], cw["inst"]
    settings(inst, a["owner"], a["cid"])
    now = inst.ok(a["owner"], "settings_get", company_id=a["cid"])
    code = now["accepted"]["content"]["profile"]["F-012"]
    content = {**now["accepted"]["content"], "profile": {**now["accepted"]["content"]["profile"], "F-012": "NEWCODE"}}
    did(inst.web_call(a["owner"], "settings_submit", company_id=a["cid"], base_version_no=now["current_version_no"], content=content, unresolved=[]))
    # the new short name waits for its confirmation: the old one is still the code of company A
    assert cpa_no(cw, b, "client_set", code=code) == "E-CLIENT-CODE-TAKEN"
    label = lambda co: inst.sql("SELECT tfai_mail_label(%s)", [co["cid"]])[0][0]  # noqa: E731
    assert label(a) == "@Corp/Invoice/" + code
    inst.sql("INSERT INTO tfai_company_key (company_id, kind, value) VALUES (%s, 'SHORT_CODE', %s) ON CONFLICT (company_id, kind) DO UPDATE SET value = excluded.value", [b["cid"], code])
    assert (label(a), label(b)) == (None, None)  # should it happen all the same, nobody's mail is read
