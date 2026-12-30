"""Step 7 (OD-206; R-287; 16.64): invoices from the owner's own Outlook mailbox, in the two ways the Owner asked for on 2026-12-30, both for reading only.
The server reads the folder of each company with the permission the owner gave (agent_mail with the box OUTLOOK), or the owner starts it in Claude, whose
connector reads (mail_check, mail_take, mail_saved). One list keeps what was taken, so a message counts once. The first test runs
worker/test/platform_mail.test.mjs: the Worker unchanged in Node against an isolated synthetic instance; Microsoft is worker/test/graph_fake.mjs. The agent with
the script itself is in tests/test_wp12_k4.py. Synthetic data only."""
import json
from datetime import timedelta

import psycopg
import pytest

from .platform_world import platform
from .test_r1c_clients import MAIL, client, clock, cpa, cw, did, enter, use  # noqa: F401
from .test_rights import by, me
from .test_worker import run_node
from .test_wp02_intake import ag, bk_login, ok, refused

NODE_TESTS = 5
SEALED = "v1." + "A" * 16 + "." + "b" * 60
GRANT = {"sealed": SEALED, "key_mark": "0123456789abcdef", "account_sha256": "a" * 64, "account": "pa…@outlook.example"}


def no(r):
    assert r.get("ok") is False, r
    return r["code"]


def own(w, tool, **p):
    """The owner in the web app."""
    return w["inst"].web_call(w["cos"]["A"]["owner"], tool, **p)


def ai(w, co, tool, **p):
    """An AI connection in the name of the owner."""
    return w["inst"].call(co["owner"], tool, company_id=co["cid"], **p)


def head(n, sender="Acme Tools <billing@tools.example>", at="2026-12-01T15:00:00Z"):
    return {"sender": sender, "received_at": at, "subject": f"Invoice {n}"}


def found(n, **more):
    return {"remote": f"AAMk-{n}_=", **head(n, **more)}


def agent(w, co):
    """One look of the agent at the Inbox of a company: a function for its steps, and one that ends the look."""
    inst = w["inst"]
    inst.call(co["owner"], "intake_request", company_id=co["cid"])
    rid = str(inst.sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING')", [co["cid"]])[0][0])
    ok(ag(w, "agent_run_requests", {}, when=w["now"]))
    step = lambda s, **p: ag(w, "agent_mail", {"company_id": co["cid"], "request_id": rid, "step": s, **p}, company=co["cid"], when=w["now"])
    end = lambda: ok(ag(w, "agent_intake_progress", {"company_id": co["cid"], "request_id": rid, "items": [], "run_state": "DONE"}, company=co["cid"], when=w["now"]))
    return step, end


def states(w, co):
    return dict(w["inst"].sql("SELECT subject, state FROM tfai_mail_message WHERE company_id = %s AND box = 'OUTLOOK'", [co["cid"]]))


@pytest.fixture(scope="module")
def ow(cw, client):  # noqa: F811
    """Two own companies with their short names; the client of the first is signed in."""
    cpa(cw, cw["cos"]["B"], "client_set", code="b123", gmail="bee.example@gmail.com", month_limit="744")
    return {**cw, "client": client}


# 16.64: the card, the sign-in at Microsoft, Disconnect
def test_the_administrator_of_the_platform_connects_and_disconnects_outlook_and_nobody_else(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "mail")
    out = run_node(w["env"], "test/platform_mail.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    inst = w["inst"]
    rows = inst.sql("SELECT user_id, end_code, sealed = repeat('0', 40), ended_at IS NOT NULL FROM tfai_mail_connection ORDER BY id")
    assert rows == [(w["admin"]["id"], "E-MAIL-REPLACED", True, True), (w["admin"]["id"], "E-MAIL-DISCONNECTED", True, True)]
    # the permission is only there encrypted, the address only in part, and neither is in the log
    kept = str(inst.sql("SELECT row_to_json(c)::text FROM tfai_mail_connection c")) + str(inst.sql("SELECT detail::text FROM tfai_audit_event")) + str(inst.sql("SELECT row_to_json(l)::text FROM tfai_event_log l"))
    assert not [x for x in ("refresh-", "access-", "synthetic.owner", "other.owner", "ms-secret") if x in kept]
    assert [a for a, in inst.sql("SELECT action FROM tfai_audit_event WHERE action LIKE 'MAILBOX_%%' ORDER BY id")] == ["MAILBOX_CONNECTED", "MAILBOX_CONNECTED", "MAILBOX_ENDED"]
    # Claude's way is for the same person and the same companies: the CPA of the platform has no mailbox here
    assert no(inst.call(me(w, "ada"), "mail_check", company_id=w["K1"])) == "E-NOT-FOUND"
    assert did(inst.call(w["admin"], "mail_check", company_id=w["O1"])) | {"ok": True} == {"ok": True, "folder": "Invoice RGA", "connected": False, "messages": []}
    assert no(by(w, "ada", "mail_connection_set", **GRANT)) == "E-NOT-FOUND" and did(by(w, "ada", "mail_connection_get"))["state"] == "NO"


def test_the_owner_connects_one_mailbox_for_all_own_companies_and_an_ai_or_a_client_never_does(ow):
    inst, a, b = ow["inst"], ow["cos"]["A"], ow["cos"]["B"]
    got = did(own(ow, "mail_connection_get"))
    assert got["state"] == "NONE" and [(c["company_id"], c["folder"], c["saved"]) for c in got["companies"]] == [(a["cid"], "Invoice A123", 0), (b["cid"], "Invoice B123", 0)]
    assert did(use(ow, ow["client"], "mail_connection_get")) == {"ok": True, "state": "NO"}  # the page of the settings asks for everybody
    for tool, p in (("mail_connection_set", GRANT), ("mail_connection_end", {})):
        assert no(use(ow, ow["client"], tool, **p)) == "E-AUTH-ROLE"
        assert no(inst.call(a["owner"], tool, **p)) == "E-USER-ACTION-REQUIRED"
    assert no(inst.call(a["owner"], "mail_connection_get")) == "E-USER-ACTION-REQUIRED"
    for bad in ({"sealed": "refresh-token-in-clear-text-0123456789012345"}, {"sealed": SEALED[:30]}, {"key_mark": "x"}, {"account_sha256": "a"}, {"account": ""}):
        r = own(ow, "mail_connection_set", **{**GRANT, **bad})
        assert (r["ok"], r["code"]) == (False, "E-INPUT"), bad
    assert not inst.sql("SELECT 1 FROM tfai_mail_connection")
    assert did(own(ow, "mail_connection_set", **GRANT))["state"] == "CONNECTED"
    got = did(own(ow, "mail_connection_get"))
    assert (got["state"], got["account"]) == ("CONNECTED", "pa…@outlook.example") and "sealed" not in json.dumps(got)
    # in a CPA edition nobody has a mailbox here
    may = lambda: inst.sql("SELECT tfai_mailbox_may(%s)", [a["owner"]["id"]])[0][0]
    assert may() is True
    with psycopg.connect(inst.super_url()) as c:
        c.execute("CREATE OR REPLACE FUNCTION public.tfai_edition() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'CPA'::text $$")
        assert c.execute("SELECT tfai_mailbox_may(%s)", [a["owner"]["id"]]).fetchone() == (False,)
        c.rollback()
    assert may() is True


# 16.64: the way of the server
def test_the_agent_reads_the_folder_of_the_company_once_and_never_sees_the_permission_of_another_box(ow):
    inst, a, b = ow["inst"], ow["cos"]["A"], ow["cos"]["B"]
    step, end = agent(ow, a)
    assert ok(step("START"))["outlook"] is True
    out = lambda s, **p: step(s, box="OUTLOOK", **p)
    look = ok(out("LOOK"))["outlook"]
    assert (look["step"], look["folder"], look["sealed"], look["renew"]) == ("LOOK", "Invoice A123", SEALED, False) and "remote" not in look
    # two messages that are equal in sender, second and subject are two; the same one twice is one
    same = [found("twin"), {**found("twin"), "remote": "AAMk-other"}]
    assert ok(out("FOUND", messages=[found(1), found(2), *same, found(1)]))["open"] == 4
    assert ok(out("FOUND", messages=[found(1), *same]))["open"] == 4
    for bad in ({"messages": "x"}, {"messages": [{"remote": "a b", **head(1)}]}, {"messages": [{**found(1), "received_at": "2026-02-31T00:00:00Z"}]}, {"messages": [{**found(1), "received_at": "yesterday"}]}, {"messages": [], "code": "no"}, {},
                {"messages": [], "ids": ["m-1"]}, {"messages": [found(1)] * 201}):
        assert refused(out("FOUND", **bad)) == "E-AGENT-MALFORMED", bad
    for s, p in (("OPEN", {}), ("OPEN", {"id": "m-1"}), ("PART", {"id": "a" * 64}), ("PART", {"id": "a" * 64, "part": "a/b"}), ("LOOK", {"id": "a" * 64}), ("ELSE", {})):
        assert refused(out(s, **p)) == "E-AGENT-MALFORMED", (s, p)
    assert refused(step("LOOK")) == refused(step("FOUND", messages=[])) == refused(step("START", box="OUTLOOK")) == "E-AGENT-MALFORMED"
    ids = ok(out("NEXT"))["messages"]
    assert len(ids) == 4 and ok(out("NEXT"))["messages"] == [] and ok(step("NEXT"))["messages"] == []  # Gmail does not see them
    one = inst.sql("SELECT message_id FROM tfai_mail_message WHERE company_id = %s AND subject = 'Invoice 1'", [a["cid"]])[0][0]
    assert one in ids
    got = ok(out("OPEN", id=one))["outlook"]
    assert (got["step"], got["remote"]) == ("OPEN", "AAMk-1_=") and ok(out("PART", id=one, part="AAx_-="))["outlook"]["part"] == "AAx_-="
    done = {"id": one, "received_at": "2026-12-01T15:00:00.000Z", "sender": "Acme Tools <billing@tools.example>", "subject": "Invoice 1", "files": ["synthMailFile11"], "skipped": 0}
    assert ok(out("DONE", message=done))["state"] == "SAVED"
    assert refused(out("OPEN", id=one)) == "E-MAIL-UNKNOWN"  # a message that was taken is not opened again
    assert ok(out("FOUND", messages=[found(1)]))["open"] == 0 and states(ow, a)["Invoice 1"] == "SAVED"
    # another company has its own folder and none of these messages
    two, end_b = agent(ow, b)
    assert ok(two("LOOK", box="OUTLOOK"))["outlook"]["folder"] == "Invoice B123"
    assert refused(two("OPEN", box="OUTLOOK", id=ids[1])) == "E-MAIL-UNKNOWN" and refused(two("DONE", box="OUTLOOK", message={**done, "id": ids[1]})) == "E-MAIL-UNKNOWN"
    end_b()
    end()
    mail = cpa(ow, a, "inbox_list")["mail"]
    assert (mail["outlook"]["folder"], mail["outlook"]["connected"], mail["outlook"]["saved"], mail["saved"]) == ("Invoice A123", True, 1, 0)
    assert "outlook.example" not in json.dumps(cpa(ow, a, "inbox_list"))  # the mailbox is named only in the settings
    log = json.dumps(cpa(ow, a, "log_list", limit=200))
    assert "Outlook was connected, for reading only." in log and "tools.example" not in log and "outlook.example" not in log


# 16.64: a message that both ways see counts once
def test_a_message_that_both_ways_see_is_saved_once(ow):
    inst, a = ow["inst"], ow["cos"]["A"]
    seen = did(ai(ow, a, "mail_check"))
    assert (seen["folder"], seen["connected"], seen["messages"]) == ("Invoice A123", True, [])
    # what the server saved is taken for Claude too, however the connector writes the sender
    plain = {"sender": "billing@TOOLS.example", "received_at": "2026-12-01T10:00:00.250-05:00", "subject": " Invoice  1"}
    got = did(ai(ow, a, "mail_check", messages=[plain, head(50)]))["messages"]
    assert [(m["state"], m.get("files")) for m in got] == [("TAKEN", 1), ("NEW", None)]
    r = did(ai(ow, a, "mail_take", messages=[plain, head(2), head(50), head(51), head(52)]))
    assert r["inbox_folder_id"] == a["roots"]["INBOX"]["folder_id"]
    assert [m["state"] for m in r["messages"]] == ["TAKEN", "WAITS", "TAKE", "TAKE", "TAKE"]  # the agent asked for number 2 a moment ago
    assert "id" not in r["messages"][0] and "path" not in r["messages"][1]
    k = {m["subject"]: m["id"] for m in r["messages"] if m["state"] == "TAKE"}
    assert {(m["path"], m["day"]) for m in r["messages"] if m["state"] == "TAKE"} == {("2026/invoice-expense", "2026-12-01")}
    assert [m["state"] for m in did(ai(ow, a, "mail_take", messages=[head(50)]))["messages"]] == ["WAITS"]  # a second conversation at the same time
    # reserved in Claude: the agent leaves it alone, also when it sees the message now
    step, end = agent(ow, a)
    out = lambda s, **p: step(s, box="OUTLOOK", **p)
    assert ok(out("FOUND", messages=[found(50), found(51), found(52)]))["open"] == 0
    for bad in ({}, {"file_ids": []}, {"file_ids": ["x"]}, {"file_ids": ["synthMailFile50"], "skipped": -1}):
        r = ai(ow, a, "mail_saved", id=k["Invoice 50"], **bad)
        assert (r["ok"], r["code"]) == (False, "E-INPUT"), bad
    assert no(ai(ow, a, "mail_saved", id="0" * 64, file_ids=["synthMailFile50"])) == "E-NOT-FOUND"
    assert no(ai(ow, ow["cos"]["B"], "mail_saved", id=k["Invoice 50"], file_ids=["synthMailFile50"])) == "E-NOT-FOUND"
    done = did(ai(ow, a, "mail_saved", id=k["Invoice 50"], file_ids=["synthMailFile50", "synthMailFile51"], skipped=1))
    assert (done["outcome"], done["state"]) == ("RECORDED", "TAKEN")
    assert did(ai(ow, a, "mail_saved", id=k["Invoice 50"], file_ids=["synthMailFile59"]))["outcome"] == "UNCHANGED"
    assert inst.sql("SELECT way, file_ids, skipped FROM tfai_mail_message WHERE message_id = %s", [k["Invoice 50"]]) == [("CLAUDE", ["synthMailFile50", "synthMailFile51"], 1)]
    # nothing was saved: the message is free, and the agent takes it with its next look
    assert did(ai(ow, a, "mail_saved", id=k["Invoice 51"], left=True))["state"] == "NEW"
    assert ok(out("FOUND", messages=[found(50), found(51), found(52)]))["open"] == 1
    assert ok(out("NEXT"))["messages"] == [k["Invoice 51"]]
    assert ok(out("DONE", message={"id": k["Invoice 51"], **{x: head(51)[x] for x in ("received_at", "sender", "subject")}, "files": ["synthMailFile61"], "skipped": 0}))["state"] == "SAVED"
    end()
    # begun in Claude and never finished: the page says so after an hour, and the agent takes it
    assert not [m for m in cpa(ow, a, "inbox_list")["mail"]["open"] if m.get("begun")]
    clock(ow, ow["now"] + timedelta(hours=1, minutes=5))
    begun = [m for m in cpa(ow, a, "inbox_list")["mail"]["open"] if m.get("begun")]
    assert [(m["subject"], m["box"]) for m in begun] == [("Invoice 52", "OUTLOOK")]
    step, end = agent(ow, a)
    assert ok(step("FOUND", box="OUTLOOK", messages=[found(52)]))["open"] >= 1
    assert k["Invoice 52"] in ok(step("NEXT", box="OUTLOOK"))["messages"]
    end()
    assert inst.sql("SELECT count(*) FROM tfai_mail_message WHERE company_id = %s AND subject IN ('Invoice 50', 'Invoice 51', 'Invoice 52')", [a["cid"]]) == [(3,)]
    log = json.dumps(cpa(ow, a, "log_list"))
    assert "An e-mail from Outlook was saved in the Inbox by the AI assistant of the owner: 2 file(s), 1 attachment(s) not accepted." in log
    for bad in ({"messages": []}, {"messages": [head(n) for n in range(21)]}, {"messages": [{"sender": "x", "subject": "y"}]}, {"messages": "all"}):
        assert no(ai(ow, a, "mail_take", **bad)) == "E-INPUT", bad


# 16.64: what goes wrong is said where it can be put right
def test_a_mailbox_that_is_closed_uses_up_no_message_and_ends_with_a_word_in_the_log(ow):
    inst, a, b = ow["inst"], ow["cos"]["A"], ow["cos"]["B"]
    clock(ow, ow["now"] + timedelta(minutes=30))
    faults = lambda co: inst.sql("SELECT code, state FROM tfai_event_log WHERE company_id = %s AND source_ref = 'mail:outlook' ORDER BY id", [co["cid"]])
    step, end = agent(ow, a)
    out = lambda s, **p: step(s, box="OUTLOOK", **p)
    ok(out("FOUND", messages=[found(70)]))
    (mine,) = [i for i in ok(out("NEXT"))["messages"] if inst.sql("SELECT subject FROM tfai_mail_message WHERE message_id = %s", [i]) == [("Invoice 70",)]]
    tries = lambda: inst.sql("SELECT state, tries FROM tfai_mail_message WHERE message_id = %s", [mine])[0]
    assert tries() == ("NEW", 1)
    for code in ("E-MAIL-SIGNIN", "E-MAIL-KEY", "E-MAIL-SECRET", "E-MAIL-WIDE", "E-MAIL-FOLDER"):
        assert ok(out("DONE", message={"id": mine, "code": code}))["state"] == "NEW"
        assert tries() == ("NEW", 0), code
        assert cpa(ow, a, "inbox_list")["mail"]["outlook"]["code"] == code
    assert {c for c, s in faults(a) if s == "OPEN"} <= {"E-MAIL-SECRET", "E-MAIL-WIDE", "E-MAIL-FOLDER"} and faults(a)
    assert "code" not in {k: v for k, v in cpa(ow, a, "inbox_list")["mail"].items() if k != "outlook"}  # Gmail is not at fault
    ok(out("FOUND", messages=[found(70)]))
    assert not [c for c, s in faults(a) if s == "OPEN"]
    end()
    # Microsoft no longer accepts the permission: the server ends the connection, and every own company hears it
    cid = inst.sql("SELECT id FROM tfai_mail_connection WHERE ended_at IS NULL")[0][0]

    def server(name, **p):
        with psycopg.connect(bk_login(inst), autocommit=True) as c:
            return c.execute("SELECT tfai_bk.mail_step(%s::jsonb, %s, %s::jsonb)", [json.dumps(ow["binding"]), name, json.dumps(p)]).fetchone()[0]
    newer = "v1." + "C" * 16 + "." + "d" * 60
    assert server("RENEWED", id=cid, sealed="clear", key_mark="0123456789abcdef")["ok"] is False
    assert server("RENEWED", id=cid, sealed=newer, key_mark="0123456789abcdef")["ok"] is True
    assert inst.sql("SELECT sealed FROM tfai_mail_connection WHERE id = %s", [cid]) == [(newer,)]
    assert server("ENDED", id=cid, code="no")["ok"] is False and server("ELSE", id=cid)["ok"] is False
    assert server("ENDED", id=cid, code="E-MAIL-SIGNIN")["ok"] is True and server("ENDED", id=cid, code="E-MAIL-SIGNIN")["ok"] is True
    for co in (a, b):
        assert faults(co)[-1] == ("E-MAIL-SIGNIN", "OPEN") and len([1 for c, _ in faults(co) if c == "E-MAIL-SIGNIN"]) == 1
    assert (did(own(ow, "mail_connection_get"))["state"], did(own(ow, "mail_connection_get"))["code"]) == ("ENDED", "E-MAIL-SIGNIN")
    step, end = agent(ow, a)
    assert ok(step("START"))["outlook"] is False and refused(step("LOOK", box="OUTLOOK")) == "E-MAIL-SIGNIN"
    end()
    # connected again: the fault is over. Disconnected: the permission is overwritten
    did(own(ow, "mail_connection_set", **GRANT))
    assert faults(a)[-1] == faults(b)[-1] == ("E-MAIL-SIGNIN", "CLOSED")
    assert did(own(ow, "mail_connection_end")) == {"ok": True, "state": "ENDED"}
    assert did(own(ow, "mail_connection_end")) == {"ok": True, "state": "ENDED", "outcome": "UNCHANGED"}
    assert inst.sql("SELECT sealed FROM tfai_mail_connection ORDER BY id DESC LIMIT 1") == [("0" * 40,)]


def test_a_backup_holds_no_permission(ow):
    """The table of the connection is a credential: no backup has it, and after a restore the owner connects again."""
    inst = ow["inst"]
    assert inst.sql("SELECT tbl, class FROM tfai_bk.table_class WHERE tbl IN ('tfai_mail_connection', 'tfai_outlook_look') ORDER BY 1") == [("tfai_mail_connection", "CREDENTIAL"), ("tfai_outlook_look", "BUSINESS_HISTORY")]
    assert inst.sql("SELECT has_table_privilege('tfai_app', 'tfai_mail_connection', 'SELECT'), has_table_privilege('tfai_backup', 'tfai_mail_connection', 'SELECT')") == [(False, False)]
