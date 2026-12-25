"""TFAI-DEC-R1C-001, web: every page for the two kinds of users (the Owner, who is the CPA, and a client) through the Worker.

Runs worker/test/clients.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the company of
test_wp16_cpa.py, files in its Inbox, a client, and one web session of each user. Then checks what the forms left in K3. Synthetic
data only: every name and address is made up."""
import json
import os

import pytest

from . import test_wp12_desk as desk
from .h2 import fid
from .test_r1c_clients import MAIL, enter
from .test_wp02_intake import ag, ok
from .test_wp09a_backup import binding_of, register_agent
from .test_wp13_invoices import web
from .test_wp16_cpa import TODAY, drive, full
from .test_worker import _uri, run_node
from operations import bk_agent_client as sig

NODE_TESTS = 15


@pytest.fixture(scope="module")
def page(tmp_path_factory, bootstrapped):
    w = full(tmp_path_factory, "r1cweb")
    inst, bk = w["inst"], w["bk"]
    mp = pytest.MonkeyPatch()
    mp.setattr(desk, "call", lambda w_, method, body: ag(w_, method, body, when=TODAY))
    co = {"cid": bk.cid, "owner": bk.owner, "home": fid("home"), "roots": {}}
    try:
        w.update(cred=sig.parse_code(register_agent(inst, "k4-r1cw", authority=False)), binding=binding_of(inst), main=fid("main"), drive={}, now=TODAY)
        desk.place(w, co)
        drive(w)
    finally:
        mp.undo()
    inst.ok(bk.owner, "company_create", legal_name="Synthetic Second Company")
    web(w, "client_set", gmail=MAIL, month_limit="30")
    code = inst.sql("SELECT public.tfai_company_code(%s)", [bk.cid])[0][0]  # the short name in the settings of the company
    # a run of the agent finds five files; nobody has looked at them yet
    inst.call(bk.owner, "intake_request", company_id=bk.cid)
    rid = str(inst.sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING')", [bk.cid])[0][0])
    ok(ag(w, "agent_run_requests", {}, when=TODAY))
    found = [{"file_id": fid("in"), "revision": f"rev-{n}", "name": name, "folder": folder} for n, (name, folder) in enumerate(
        (("Synthetic lease.pdf", "2026/30-Expense-Invoice"), ("Synthetic bank June.pdf", "2026/10-Bank-Statement"), ("Synthetic notice.pdf", "2025/60-CRA"),
        ("Synthetic hours June.pdf", "2026/40-Payroll-Timesheets"), ("Synthetic receipt.pdf", "2026/30-Expense-Invoice")))]
    # three of its e-mails: one was saved, of one an attachment was not accepted, one could not be read
    mail = lambda step, **p: ok(ag(w, "agent_mail", {"company_id": bk.cid, "request_id": rid, "step": step, **p}, company=bk.cid, when=TODAY))  # noqa: E731
    mail("FOUND", ids=["m1", "m2", "m3"])
    mail("NEXT")
    seen = {"received_at": "2026-06-03T15:00:00.000Z", "sender": "Synthetic Supplies <billing@synthetic.example>"}
    mail("DONE", message={"id": "m1", **seen, "subject": "Synthetic receipt", "skipped": 0, "files": [found[4]["file_id"]]})
    mail("DONE", message={"id": "m2", **seen, "subject": "Synthetic order", "skipped": 1, "files": [fid("in")]})
    inst.sql("UPDATE tfai_mail_message SET tries = 3 WHERE message_id = 'm3'")
    mail("DONE", message={"id": "m3", **seen, "subject": "Synthetic invoice 9", "code": "E-MAIL-READ"})
    ok(ag(w, "agent_intake_progress", {"company_id": bk.cid, "request_id": rid, "items": found, "run_state": "DONE",
                                           "folders": sorted({f["folder"] for f in found} | {"2026", "2025", "2026/25-Tax-Form", "2026/29-CRA-Report"})}, company=bk.cid, when=TODAY))
    r, owner = enter(w, inst.web_subject(bk.owner), "")
    assert r["ok"], r
    r, client = enter(w, "google-client-web", MAIL)
    assert r["ok"], r
    b = json.loads(owner["binding"])
    fixture = {"dsn": _uri(inst.app_dsn()), "owner": owner["raw"], "client": client["raw"], "a": bk.cid, "code": code, "today": TODAY.date().isoformat(), "mail": MAIL, "out": str(tmp_path_factory.mktemp("r1c-web")),
               "binding": {**b, "schema_head": b["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_R1C_FIXTURE=json.dumps(fixture))}


def test_every_page_for_the_cpa_and_for_a_client(page):
    out = run_node(page["env"], "test/clients.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = page["inst"], page["bk"].cid
    assert dict(inst.sql("SELECT name, state || CASE WHEN recheck_at IS NOT NULL THEN ' CHECK' ELSE '' END FROM tfai_inbox_file WHERE company_id = %s", [cid])) == {
        "Synthetic lease.pdf": "ACCEPTED", "Synthetic bank June.pdf": "REJECTED CHECK", "Synthetic notice.pdf": "WAITING",
        "Synthetic hours June.pdf": "ACCEPTED", "Synthetic receipt.pdf": "CORRECTION"}
    assert inst.sql("SELECT title, state FROM tfai_client_todo WHERE company_id = %s AND kind = 'MANUAL'", [cid]) == [("Send the lease of the office", "CLOSED"), ("Send the form of the year", "POSTPONED")]
    assert inst.sql("SELECT part FROM (SELECT detail ->> 'part' AS part FROM tfai_audit_event WHERE company_id = %s AND action = 'YEAR_FILES_ORDERED') q", [cid]) == [("REPORTS",)]
