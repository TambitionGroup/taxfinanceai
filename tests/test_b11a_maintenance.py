"""B-11A minimum maintenance mode (FSD 0.3 FC-10.10, §4.10, I-14; D5) through the H-1 call contract
and the Operator CLI. Synthetic data only."""
import json
import threading
import time

import psycopg
import pytest
from django.core.management import call_command
from django.core.management.base import CommandError

from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import code, cred_of, ok
from .test_b03_membership import grant
from .test_b06_proposals import LINES, approved, proposal
from .test_b07_ledger import company


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b11a")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B", "LATE-1")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


def mode():
    return super_sql("SELECT mode FROM tfai_instance WHERE id = 1")[0][0]


@pytest.fixture
def normal_after():
    yield
    super_sql("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")


@pytest.mark.tid("T05-18")
def test_every_proposal_transition_is_refused_in_maintenance_without_state_change(users, normal_after):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    draft = proposal(fx, submit=False)
    pending = proposal(fx)
    ready = approved(fx)
    before = super_sql("SELECT id, status, lock_version, current_version_no FROM tfai_proposal "
                       "WHERE company_id = %s ORDER BY id", [a])
    call_command("tfai_maintenance", on=True)
    assert mode() == "MAINTENANCE"
    attempts = [
        ("proposal_create", dict(kind="EXPENSE", content={"entry_date": "2026-03-15", "lines": LINES})),
        ("proposal_revise", dict(proposal_id=draft["proposal_id"], lock_version=draft["lock_version"],
                                 content={"entry_date": "2026-03-15", "lines": LINES})),
        ("proposal_validate", dict(proposal_id=draft["proposal_id"], lock_version=draft["lock_version"])),
        ("proposal_submit", dict(proposal_id=draft["proposal_id"], lock_version=draft["lock_version"])),
        ("proposal_decide", dict(proposal_id=pending["proposal_id"], lock_version=pending["lock_version"],
                                 version_no=pending["version_no"], content_sha256=pending["content_sha256"],
                                 decision="APPROVE")),
        ("posting_attest", dict(proposal_id=ready["proposal_id"], lock_version=ready["lock_version"], external_key="JE-M")),
        ("proposal_withdraw", dict(proposal_id=draft["proposal_id"], lock_version=draft["lock_version"])),
    ]
    for tool, inp in attempts:
        who = u["OWNER-A"] if tool == "proposal_decide" else u["USER-A"]
        assert code(who, tool, company_id=a, **inp) == "E-MAINTENANCE", tool
    assert ok(u["OWNER-A"], "worklist", company_id=a)["proposals_by_status"]["PENDING_APPROVAL"] == 1  # reads work
    assert super_sql("SELECT id, status, lock_version, current_version_no FROM tfai_proposal "
                     "WHERE company_id = %s ORDER BY id", [a]) == before
    call_command("tfai_maintenance", off=True)
    assert mode() == "NORMAL"
    acts = [r[0] for r in super_sql("SELECT action FROM tfai_audit_event WHERE actor_kind = 'OPERATOR' "
                                    "AND action LIKE 'MAINTENANCE_%%' ORDER BY id DESC LIMIT 2")]
    assert acts == ["MAINTENANCE_OFF", "MAINTENANCE_ON"]


def test_operator_cli_writers_refuse_in_maintenance(users, normal_after):
    u = users["u"]
    call_command("tfai_maintenance", on=True)
    with pytest.raises(CommandError, match="E-MAINTENANCE"):
        call_command("tfai_entitlement", email=u["LATE-1"].email, grant="COMPANY_CREATE")
    with pytest.raises(CommandError, match="E-MAINTENANCE"):
        call_command("tfai_account", email=u["LATE-1"].email, deactivate=True)
    assert not super_sql("SELECT count(*) FROM tfai_entitlement WHERE user_id = %s", [u["LATE-1"].pk])[0][0]
    assert super_sql("SELECT is_active FROM auth_user WHERE id = %s", [u["LATE-1"].pk])[0][0] is True
    call_command("tfai_maintenance", on=True)  # idempotent
    call_command("tfai_maintenance", off=True)
    grant(u["LATE-1"], "COMPANY_CREATE")  # writers work again


def test_maintenance_waits_for_an_in_flight_writer_and_then_refuses_new_ones(users, normal_after):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    writer = psycopg.connect(app_dsn())  # one Worker call, not yet committed
    res = writer.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)", [
        "mapping_create", json.dumps(cred_of(u["USER-A"])),
        json.dumps({"company_id": str(a), "kind": "STATEMENT", "spec": {"date_column": "d", "date_format": "%Y-%m-%d",
                                                                   "description_column": "x", "amount_column": "a",
                                                                   "positive_is": "CREDIT"}})]).fetchone()[0]
    assert res["ok"] is True
    done = threading.Event()
    t = threading.Thread(target=lambda: (call_command("tfai_maintenance", on=True), done.set()), daemon=True)
    t.start()
    time.sleep(0.6)
    assert not done.is_set() and mode() == "NORMAL"  # drained: waits for the writer's shared lock
    writer.commit()
    writer.close()
    t.join(10)
    assert done.is_set() and mode() == "MAINTENANCE"
    assert super_sql("SELECT count(*) FROM tfai_csv_mapping WHERE id = %s", [res["mapping_id"]])[0][0] == 1
    assert code(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic",
                display_name="Later", identifier="9999") == "E-MAINTENANCE"
    assert not super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'DENY_%%' "
                         "AND detail->>'tool' = 'account_register'", [a])[0][0]  # refusal writes nothing
