"""WP-02 increment B, K2: the Worker's part of on-demand intake (worker/src/intake.js, backup.js, web.js, inbox_view.js,
tools.js; FSD 1.0 FU-1 step 3, FU-2 step 1 and "Status"; TFAI-DEC-R1A-002).

Runs worker/test/intake.test.mjs in Node against an isolated synthetic instance: one automation agent registered through
the Operator command and bound to two synthetic companies, each with an open intake request, and the tfai_backup login
as the agent channel's and the wake-up's database. Then checks in K3 what the Worker's requests left: the agent's
registered web app, one wake-up sent and one failed, and the listing of a run. Synthetic data only."""
import json
import os
import uuid

import pytest

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import binding_of, bk_login, register_agent
from .test_worker import _uri, run_node

NODE_TESTS = 11
WEBAPP_URL = "https://script.google.com/macros/s/AKfycbSyntheticWorkerTest0001/exec"  # synthetic


@pytest.fixture(scope="module")
def ww(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp02-worker")
    inst = Inst("ww", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-ww"), "--password-file", str(pw))
    code = register_agent(inst, "k4-intake-worker", authority=False)
    cos = {}
    for n in ("A", "B"):
        owner = inst.user(f"owner-ww-{n}")
        inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
        cid = inst.ok(owner, "company_create", legal_name=f"CO-WW-{n} Synthetic")["company_id"]
        assert inst.ok(owner, "agent_bind", company_id=cid)["state"] == "BOUND"
        req = inst.ok(owner, "intake_request", company_id=cid)
        assert req["state"] == "REQUESTED" and req["wake_due"] is True, req
        cos[n.lower()] = {"cid": cid, "req": req["request_id"]}
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "backup_dsn": _uri(bk_login(inst)), "webapp_url": WEBAPP_URL, **cos}
    yield {"inst": inst, "env": dict(os.environ, TFAI_WP02_FIXTURE=json.dumps(fixture)), "code": code, **cos}


@pytest.mark.req("INT-016")
@pytest.mark.req("YIN-006")
def test_worker_intake_tools_wake_up_and_inbox_view(ww):
    inst = ww["inst"]
    out = run_node(ww["env"], "test/intake.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-3000:]
    agent_id = sig.parse_code(ww["code"]).agent_id
    # the web app the agent registered through the Worker (the refused URL left nothing)
    assert inst.sql("SELECT webapp_url FROM tfai_agent WHERE id = %s", [agent_id]) == [(WEBAPP_URL,)]
    # A: woken once (SENT; the second view within five minutes was not due); B: one wake-up, which failed. The run then
    # took both requests (RUNNING, attempts reset) and listed one file of A.
    rows = dict((r[0], r[1:]) for r in inst.sql(
        "SELECT id::text, state, last_wake_result, run_count FROM tfai_intake_request"))
    assert rows == {ww["a"]["req"]: ("RUNNING", "SENT", 1), ww["b"]["req"]: ("RUNNING", "FAILED", 1)}, rows
    assert inst.sql("SELECT file_id, revision, step, state FROM tfai_intake_item WHERE request_id = %s",
                    [ww["a"]["req"]]) == [("synthFile0001", "r1", "LISTED", "PENDING")]
    # the refusals of the agent channel are audited (the web-app URL and the company header)
    audited = {r[0] for r in inst.sql("SELECT detail ->> 'code' FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'")}
    assert "E-AGENT-WEBAPP-URL" in audited and len(audited) == 2, audited


@pytest.mark.req("OPS-001")
def test_the_web_channel_reaches_the_inbox_tools_and_no_other_intake_tool(ww):
    """The web channel's tool list (tfai_call_entry_app): the Inbox view's four tools pass to the session check; the AI
    chat's root request and unbinding stay outside it (the page has buttons and hidden fields only)."""
    inst = ww["inst"]
    b = json.dumps(binding_of(inst))
    entry = lambda tool: inst.sql("SELECT tfai_call_entry_app(%s::jsonb, %s, %s) ->> 'code'", [b, "0" * 64, tool])[0][0]
    for tool in ("intake_status", "intake_request", "intake_cancel", "agent_bind"):
        assert entry(tool) == "E-WEB-SESSION", tool
    for tool in ("drive_root_request", "agent_unbind", "agent_roots", "agent_run_requests"):
        assert entry(tool) == "E-UNKNOWN-TOOL", tool
