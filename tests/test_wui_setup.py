"""One-step set-up of a company (OD-080; FSD 1.0 Part B FU-1, FU-2; schema head 47): who may ask, one open set-up per company,
its own scope, and the reverse with a set-up open. The steps with K4 and a Drive are in worker/test/k4_intake.test.mjs.
Synthetic data only."""
import uuid

import pytest

from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import register_agent
from .test_wui_folders import _functions, _head


@pytest.fixture(scope="module")
def su(tmp_path_factory, bootstrapped):
    inst = Inst("setup", tmp_path_factory.mktemp("setup")).install()
    pw = inst.tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-setup"), "--password-file", str(pw))
    inst.users = []
    inst.companies = []
    for n in ("a", "b"):
        u = inst.user(f"owner-setup-{n}")
        inst.manage("tfai_entitlement", "--email", u["email"], "--grant", "COMPANY_CREATE")
        inst.users.append(u)
        inst.companies.append(inst.ok(u, "company_create", legal_name=f"CO-SETUP-{n.upper()} Synthetic")["company_id"])
    yield inst


@pytest.mark.req("SRC-007")
def test_a_set_up_needs_the_agent_and_the_owner_and_is_asked_once(su):
    a, b = su.users
    ca, _ = su.companies
    ask = lambda u=a, **p: su.call(u, "company_setup_request", company_id=ca, **p)  # noqa: E731
    assert ask()["code"] == "E-INPUT-AGENT"  # no automation agent yet: nothing is left behind
    assert su.sql("SELECT count(*) FROM tfai_intake_request") == [(0,)]
    register_agent(su, "k4-setup", authority=False)
    assert ask(b)["ok"] is False  # another owner's company
    for bad in ({"folder_id": "a/b"}, {"new_folders": "maybe"}, {"folder_id": "synthFolder01", "new_folders": True}):
        assert ask(**bad)["code"] == "E-INPUT-FOLDER", bad
    first = su.ok(a, "company_setup_request", company_id=ca)
    again = su.ok(a, "company_setup_request", company_id=ca, folder_id="synthFolder01")  # the choice joins the open set-up
    assert (again["request_id"], again["coalesced"], first["coalesced"]) == (first["request_id"], True, False)
    assert su.sql("SELECT scope, setup FROM tfai_intake_request") == [("SETUP", {"ask": {"folder_id": "synthFolder01"}})]
    st = su.ok(a, "intake_status", company_id=ca)
    assert (st["request"], st["setup"]["state"], st["wake_request_id"], st["wake_due"]) == (None, "REQUESTED", first["request_id"], True)
    assert "ask" not in st["setup"]["result"] and st["binding"]
    # a set-up is not a scope of an intake of documents
    assert su.call(a, "intake_request", company_id=ca, scope="SETUP")["ok"] is False


@pytest.mark.req("SRC-007")
def test_the_reverse_cancels_an_open_set_up_and_the_functions_come_back_unchanged(su):
    tools = "SELECT md5(string_agg(t::text, '|' ORDER BY name)), count(*) FILTER (WHERE name = 'company_setup_request') FROM tfai_tool t"
    here = _functions(su), su.sql(tools)
    assert here[1][0][1] == 1
    assert su.sql("SELECT count(*) FROM tfai_intake_request WHERE scope = 'SETUP' AND closed_at IS NULL") == [(1,)]
    su.manage("migrate", "--database", "operator", "banking", "0032_inbox_folders")
    assert _head(su) == 46 and su.sql(tools)[0][1] == 0 and not [r for r in _functions(su) if "setup" in r[0]]
    assert su.sql("SELECT state, closed_at IS NOT NULL FROM tfai_intake_request") == [("CANCELLED", True)]
    assert su.ok(su.users[0], "intake_request", company_id=su.companies[0])["state"] == "REQUESTED"
    su.manage("migrate", "--database", "operator", "--noinput")
    assert _head(su) == 63 and (_functions(su), su.sql(tools)) == here
