"""B-10 Skill v1 through the H-1 tools (FSD 0.3 FC-08.01, 08.03, 08.05–08.08, 08.10, 08.11; §4.9, §7.5).
MOCK_A and MOCK_B only; paid providers refuse before any I/O. Synthetic companies and lines only."""
import datetime
import json
import os
import re
import threading
import time
import uuid

import psycopg
import pytest
from django.core.management import call_command

from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import call, code, cred_of, ok
from .test_b03_membership import accept, create_self, grant, invite
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_h1_sources import register
from skills.adapters import MockA, MockB, PaidAdapter
from skills.runner import run_once

CATS = ["TRANSACTIONS", "DESCRIPTIONS", "AMOUNTS"]


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b10")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "USER-X", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


@pytest.fixture(autouse=True)
def real_clock():
    yield
    super_sql("DELETE FROM tfai_clock_override")
    super_sql("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")


def set_clock(at):
    super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at", [at])


def now_db():
    return super_sql("SELECT clock_timestamp()")[0][0]


def skill_company(users, owner="OWNER-A", members=(("USER-A", "USER"), ("CPA-A", "CPA"), ("USER-X", "USER")),
                  providers=("MOCK_A", "MOCK_B"), categories=CATS, max_calls=3, descriptions=("Synthetic OFFICE chair",)):
    u = users["u"]
    o = u[owner]
    a = create_self(o, f"CO-S {uuid.uuid4().hex[:6]} Synthetic")
    for k, role in members:
        assert accept(u[k], invite(o, a, u[k].email, role)).status_code == 302
    ok(o, "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")
    acct = ok(o, "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    smap = ok(o, "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    rows = [(f"2026-06-{i + 1:02d}", d, "-25.00", "") for i, d in enumerate(descriptions)]
    total = f"{25 * len(rows):.2f}"
    src = register(o, a, csv_bytes(("date", "description", "amount", "ref"), rows), f"s-{uuid.uuid4().hex[:8]}.csv",
                   "text/csv")["source_id"]
    st = ok(o, "statement_import", company_id=a, source_id=src, account_id=acct, mapping_id=smap, period_start="2026-06-01",
            period_end="2026-06-30", opening=total, closing="0.00")["statement_id"]
    lines = [str(r[0]) for r in super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [st])]
    ok(o, "provider_policy_set", company_id=a, allowed_providers=list(providers), allowed_categories=list(categories),
       max_calls_per_task=max_calls)
    v = activate(o, a, ok(o, "skill_draft", company_id=a, template_key="TXN_CATEGORIZE_V1")["skill_version_id"])
    return {"u": u, "A": a, "owner": o, "lines": lines, "skill": v, "src": src}


def activate(owner, a, vid):
    d = ok(owner, "skill_delta", company_id=a, skill_version_id=vid)
    ok(owner, "skill_activate", company_id=a, skill_version_id=vid, delta_sha256=d["delta_sha256"])
    return vid


def task(sx, who="USER-A", lines=None):
    return ok(sx["u"][who], "task_create", company_id=sx["A"], skill_version_id=sx["skill"],
              line_ids=lines or sx["lines"])["task_id"]


def relay(sx, who="USER-A"):
    return lambda tool, **kw: call(sx["u"][who], tool, **kw)


def run_row(rid):
    return super_sql("SELECT status, failure_code, ended_at IS NOT NULL FROM tfai_task_run WHERE id = %s", [rid])[0]


def task_row(tid):
    return super_sql("SELECT status, budget_calls_used, budget_calls_max, current_run_id FROM tfai_task WHERE id = %s", [tid])[0]


def skill_proposals(a):
    return super_sql("SELECT id, status, origin, origin_run_id FROM tfai_proposal WHERE company_id = %s AND origin = 'SKILL'",
                     [a])


def task_exc(tid):
    return sorted((r[0], r[1]) for r in super_sql(
        "SELECT code, risk FROM tfai_exception WHERE subject_type = 'TASK' AND subject_id = %s", [tid]))


# ---------------------------------------------------------------- T08-01 / T08-02
@pytest.mark.tid("T08-01")
def test_activated_skill_run_with_mock_a_writes_draft_proposals_only(users):
    sx = skill_company(users, descriptions=("Synthetic OFFICE chair", "Synthetic TRAVEL taxi"))
    u, a = sx["u"], sx["A"]
    draft = ok(sx["owner"], "skill_draft", company_id=a, template_key="TXN_CATEGORIZE_V1", providers=["MOCK_A"])
    assert draft["status"] == "DRAFT" and re.fullmatch(r"[0-9a-f]{64}", draft["spec_sha256"])
    assert code(u["USER-A"], "task_create", company_id=a, skill_version_id=draft["skill_version_id"],
                line_ids=sx["lines"]) == "E-SKILL-INACTIVE"  # no run on DRAFT
    d = ok(sx["owner"], "skill_delta", company_id=a, skill_version_id=draft["skill_version_id"])
    assert d["delta"]["providers"] == {"added": [], "removed": ["MOCK_B"]}
    assert code(u["USER-A"], "skill_activate", company_id=a, skill_version_id=draft["skill_version_id"],
                delta_sha256=d["delta_sha256"]) == "E-AUTH-ROLE"
    assert code(sx["owner"], "skill_activate", company_id=a, skill_version_id=draft["skill_version_id"],
                delta_sha256="0" * 64) == "E-VER-STALE"
    t = task(sx)
    res = run_once(relay(sx), a, t, MockA())
    assert res["ok"] and res["accepted"] is True and res["run_status"] == "SUCCEEDED"
    props = skill_proposals(a)
    assert len(props) == 2 and {p[1] for p in props} == {"PROPOSED"} and {p[3] for p in props} == {uuid.UUID(res["run_id"])}
    accounts = {ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p[0])["content"]["lines"][0]["account"] for p in props}
    assert accounts == {"6200 Office", "6300 Travel"}
    assert not super_sql("SELECT count(*) FROM tfai_confirmation WHERE company_id = %s", [a])[0][0]
    assert task_row(t)[:2] == ("COMPLETED", 1)


@pytest.mark.tid("T08-02")
def test_malformed_output_fails_the_run_and_writes_no_proposal(users):
    sx = skill_company(users)
    t = task(sx)
    res = run_once(relay(sx), sx["A"], t, MockA(mode="malformed"))
    assert res["accepted"] is False and run_row(res["run_id"])[:2] == ("FAILED", "SKILL_OUTPUT_INVALID")
    assert ("SKILL_OUTPUT_INVALID", "MEDIUM") in task_exc(t) and skill_proposals(sx["A"]) == []
    assert task_row(t)[0] == "PAUSED_FOR_HANDOFF"


# ---------------------------------------------------------------- payload isolation (T09-03, T09-10)
@pytest.mark.tid("T09-03", "T09-10")
def test_payload_holds_only_the_current_company_masked_and_no_secret(users, monkeypatch):
    monkeypatch.setenv("TFAI_CLAUDE_API_KEY", "TFAI-SYNTHETIC-CANARY-SECRET-0001")
    co_a = skill_company(users, descriptions=("CANARY-COA-7731 OFFICE",))
    co_b = skill_company(users, owner="OWNER-B", members=(), descriptions=("CO-B Synthetic SOFTWARE 12345678901",))
    assert code(co_b["owner"], "task_create", company_id=co_b["A"], skill_version_id=co_b["skill"],
                line_ids=co_a["lines"]) == "E-NOT-FOUND"
    t = task(co_b, who="OWNER-B")
    mock = MockB()
    res = run_once(relay(co_b, "OWNER-B"), co_b["A"], t, mock)
    assert res["accepted"] is True and len(mock.captured) == 1
    blob = json.dumps(mock.captured[0])
    assert "CO-B Synthetic SOFTWARE" in blob and "*******8901" in blob  # masked identifier
    assert "CANARY-COA" not in blob and str(co_a["A"]) not in blob and str(co_b["A"]) not in blob
    assert not set(re.findall(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", blob)) - {res["run_id"]}
    stored = json.dumps([r[0] for r in super_sql(
        "SELECT row_to_json(x)::text FROM (SELECT * FROM tfai_task_run WHERE company_id = %s) x "
        "UNION ALL SELECT row_to_json(e)::text FROM tfai_audit_event e WHERE company_id = %s "
        "UNION ALL SELECT row_to_json(x)::text FROM tfai_exception x WHERE company_id = %s", [co_b["A"]] * 3)])
    assert "TFAI-SYNTHETIC-CANARY-SECRET" not in blob + stored


# ---------------------------------------------------------------- start guards (T09-04.1, T09-07, T09-09, T09-12)
@pytest.mark.tid("T09-04.1")
def test_provider_outside_policy_is_denied_before_payload_assembly(users):
    sx = skill_company(users, owner="OWNER-B", members=(), providers=("MOCK_A",))
    t = task(sx, who="OWNER-B")
    mock = MockB()
    res = run_once(relay(sx, "OWNER-B"), sx["A"], t, mock)
    assert res["code"] == "E-POL-PROVIDER" and mock.calls == 0 and task_row(t)[1] == 0
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'DENY_TASK_RUN_START'",
                     [sx["A"]])[0][0] == 1


@pytest.mark.tid("T09-07")
def test_paid_providers_are_disabled_with_no_network_call(users):
    sx = skill_company(users, providers=("MOCK_A", "CLAUDE"))
    assert code(sx["owner"], "provider_policy_set", company_id=sx["A"], allowed_providers=["MOCK_A"],
                allowed_categories=CATS, max_calls_per_task=3, paid_enabled=True) == "E-PAID-DISABLED"
    t = task(sx)
    paid = PaidAdapter("CLAUDE")
    assert run_once(relay(sx), sx["A"], t, paid)["code"] == "E-PAID-DISABLED"
    assert paid.network_calls == 0 and task_row(t)[1] == 0


@pytest.mark.tid("T09-09")
def test_a_second_running_run_is_refused(users):
    sx = skill_company(users)
    t = task(sx)
    first = ok(sx["u"]["USER-A"], "task_run_start", company_id=sx["A"], task_id=t, provider="MOCK_A")
    assert code(sx["u"]["USER-A"], "task_run_start", company_id=sx["A"], task_id=t, provider="MOCK_A") == "E-RUN-ACTIVE"
    with pytest.raises(psycopg.errors.UniqueViolation):  # the partial unique index holds without the tool
        super_sql("INSERT INTO tfai_task_run SELECT (jsonb_populate_record(NULL::tfai_task_run, "
                  "to_jsonb(r) || jsonb_build_object('id', gen_random_uuid()))).* FROM tfai_task_run r WHERE id = %s",
                  [first["run_id"]])


@pytest.mark.tid("T09-12")
def test_skill_categories_outside_policy_are_denied_before_payload_assembly(users):
    sx = skill_company(users, owner="OWNER-B", members=(), categories=("TRANSACTIONS",))
    t = task(sx, who="OWNER-B")
    mock = MockB()
    assert run_once(relay(sx, "OWNER-B"), sx["A"], t, mock)["code"] == "E-POL-CATEGORY"
    assert mock.calls == 0 and task_row(t)[1] == 0


# ---------------------------------------------------------------- result-write rechecks (T09-13, T09-14, T09-15)
def start(sx, t, who="USER-A", provider="MOCK_A"):
    return ok(sx["u"][who], "task_run_start", company_id=sx["A"], task_id=t, provider=provider)


def result(sx, started, who="USER-A", adapter=None):
    out = (adapter or MockA()).invoke(started["request"])["output"]
    return call(sx["u"][who], "task_run_result", company_id=sx["A"], run_id=started["run_id"], epoch=started["epoch"],
                output=out)


@pytest.mark.tid("T09-13")
def test_revoked_initiator_makes_the_result_stale(users):
    sx = skill_company(users)
    t = task(sx, who="USER-X")
    s = start(sx, t, who="USER-X")
    mid = [m for m in ok(sx["owner"], "member_list", company_id=sx["A"])["members"] if m["user_id"] == sx["u"]["USER-X"].pk][0]
    ok(sx["owner"], "membership_change", company_id=sx["A"], membership_id=mid["membership_id"], action="REVOKE")
    assert result(sx, s, who="USER-X")["code"] == "E-NOT-FOUND"  # the revoked session itself cannot relay
    res = result(sx, s, who="USER-A")
    assert res["accepted"] is False and res["run_status"] == "REJECTED_STALE" and res["reason"] == "INITIATOR"
    assert ("RUN_REJECTED_STALE", "MEDIUM") in task_exc(t) and skill_proposals(sx["A"]) == []
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'RUN_REJECTED_STALE'",
                     [sx["A"]])[0][0] == 1


def test_only_the_initiator_relays_a_live_run(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    assert result(sx, s, who="CPA-A")["code"] == "E-RUN-STALE" and run_row(s["run_id"])[0] == "RUNNING"
    stale_epoch = dict(s, epoch=s["epoch"] + 1)
    assert result(sx, stale_epoch)["code"] == "E-EPOCH-STALE"
    assert result(sx, s)["accepted"] is True


@pytest.mark.tid("T09-14")
def test_policy_change_before_the_result_makes_it_stale(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    ok(sx["owner"], "provider_policy_set", company_id=sx["A"], allowed_providers=["MOCK_B"], allowed_categories=CATS,
       max_calls_per_task=3)
    res = result(sx, s)
    assert res["run_status"] == "REJECTED_STALE" and res["reason"] == "POLICY" and skill_proposals(sx["A"]) == []
    assert code(sx["u"]["USER-A"], "task_run_start", company_id=sx["A"], task_id=t, provider="MOCK_A") == "E-POL-PROVIDER"


@pytest.mark.tid("T09-15")
def test_skill_version_change_before_the_result_makes_it_stale(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    v2 = ok(sx["owner"], "skill_draft", company_id=sx["A"], template_key="TXN_CATEGORIZE_V1")["skill_version_id"]
    activate(sx["owner"], sx["A"], v2)
    assert super_sql("SELECT status FROM tfai_skill_version WHERE id = %s", [sx["skill"]])[0][0] == "SUPERSEDED"
    res = result(sx, s)
    assert res["run_status"] == "REJECTED_STALE" and res["reason"] == "SKILL_VERSION" and skill_proposals(sx["A"]) == []


# ---------------------------------------------------------------- lease, budget, recovery (T09-16, T09-17, T09-18, T09-21)
@pytest.mark.tid("T09-16")
def test_crashed_run_is_abandoned_on_next_access_without_retry(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    set_clock(now_db() + datetime.timedelta(minutes=6))
    got = ok(sx["u"]["USER-A"], "task_get", company_id=sx["A"], task_id=t)
    assert got["status"] == "PAUSED_FOR_HANDOFF" and got["runs"][0]["status"] == "ABANDONED"
    assert run_row(s["run_id"])[0] == "ABANDONED" and task_row(t)[1] == 1 and task_row(t)[3] is None
    assert ("RUN_ABANDONED", "LOW") in task_exc(t)
    assert len(got["runs"]) == 1  # no automatic retry
    again = start(sx, t)
    assert run_row(again["run_id"])[0] == "RUNNING" and task_row(t)[1] == 2


@pytest.mark.tid("T09-17")
def test_result_after_the_lease_is_discarded(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    set_clock(now_db() + datetime.timedelta(minutes=5, seconds=1))
    res = result(sx, s)
    assert res["accepted"] is False and res["run_status"] == "ABANDONED" and res["reason"] == "LEASE_EXPIRED"
    assert skill_proposals(sx["A"]) == [] and task_row(t)[1] == 1


@pytest.mark.tid("T09-18")
def test_budget_reservation_is_atomic_and_failed_calls_stay_counted(users):
    sx = skill_company(users, max_calls=2)
    t = task(sx)
    holder = psycopg.connect(app_dsn())  # (a) first start holds the task row lock, uncommitted
    first = holder.execute("SELECT tfai_api_call('task_run_start', %s::jsonb, %s::jsonb)", [
        json.dumps(cred_of(sx["u"]["USER-A"])), json.dumps({"company_id": str(sx["A"]), "task_id": t,
                                                             "provider": "MOCK_A"})]).fetchone()[0]
    assert first["ok"]
    box = {}
    th = threading.Thread(target=lambda: box.update(r=call(sx["u"]["CPA-A"], "task_run_start", company_id=sx["A"],
                                                           task_id=t, provider="MOCK_B")), daemon=True)
    th.start()
    time.sleep(0.5)
    assert th.is_alive()  # serialized on the task row
    holder.commit()
    holder.close()
    th.join(10)
    assert box["r"]["code"] == "E-RUN-ACTIVE" and task_row(t)[1] == 1
    assert super_sql("SELECT count(*) FROM tfai_task_run WHERE task_id = %s", [t])[0][0] == 1
    t2 = task(sx)  # (b) exhaustion on a separate task
    start(sx, t2)
    set_clock(now_db() + datetime.timedelta(minutes=6))
    ok(sx["u"]["USER-A"], "task_get", company_id=sx["A"], task_id=t2)       # run 1 ABANDONED
    super_sql("DELETE FROM tfai_clock_override")
    res = run_once(relay(sx), sx["A"], t2, MockB(mode="outage"))            # run 2 FAILED
    assert res["run_status"] == "FAILED" and run_row(res["run_id"])[1] == "PROVIDER_UNAVAILABLE"
    assert code(sx["u"]["USER-A"], "task_run_start", company_id=sx["A"], task_id=t2, provider="MOCK_A") == "E-BUDGET"
    assert task_row(t2)[1:3] == (2, 2)


@pytest.mark.tid("T09-21")
def test_lease_boundary_is_strict_and_terminal_runs_never_change(users):
    sx = skill_company(users)
    t0 = now_db()
    set_clock(t0)
    t = task(sx)
    s = start(sx, t)
    lease = super_sql("SELECT lease_expires_at FROM tfai_task_run WHERE id = %s", [s["run_id"]])[0][0]
    assert lease == t0 + datetime.timedelta(minutes=5)
    set_clock(lease - datetime.timedelta(microseconds=1))
    assert result(sx, s)["run_status"] == "SUCCEEDED"
    t2 = task(sx, lines=sx["lines"])
    set_clock(t0)
    s2 = start(sx, t2)
    set_clock(lease)  # exactly at expiry
    assert result(sx, s2)["run_status"] == "ABANDONED"
    assert result(sx, s2)["code"] == "E-RUN-STALE" and run_row(s2["run_id"])[0] == "ABANDONED"


# ---------------------------------------------------------------- maintenance during a run (T09-20)
@pytest.mark.tid("T09-20")
def test_result_during_maintenance_is_discarded_without_any_write(users):
    sx = skill_company(users)
    t = task(sx)
    s = start(sx, t)
    before = super_sql("SELECT row_to_json(r)::text FROM tfai_task_run r WHERE id = %s", [s["run_id"]])[0][0]
    audits = super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [sx["A"]])[0][0]
    call_command("tfai_maintenance", on=True)
    assert result(sx, s)["code"] == "E-MAINTENANCE"
    assert code(sx["u"]["USER-A"], "task_get", company_id=sx["A"], task_id=t) == "E-MAINTENANCE"  # access writes: refused
    assert super_sql("SELECT row_to_json(r)::text FROM tfai_task_run r WHERE id = %s", [s["run_id"]])[0][0] == before
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [sx["A"]])[0][0] == audits
    assert skill_proposals(sx["A"]) == []
    call_command("tfai_maintenance", off=True)
    set_clock(now_db() + datetime.timedelta(minutes=6))
    got = ok(sx["u"]["USER-A"], "task_get", company_id=sx["A"], task_id=t)
    assert got["runs"][0]["status"] == "ABANDONED" and task_row(t)[1] == 1 and len(got["runs"]) == 1


# ---------------------------------------------------------------- AI disabled (T10-02), isolation and guards
@pytest.mark.tid("T10-02")
def test_with_all_ai_disabled_records_approvals_and_snapshot_ages_stay_accessible(users):
    from .test_b06_proposals import proposal
    from .test_b07_ledger import company, entry, posted, snapshot
    fx = company(users)
    pending = proposal(fx)
    att = posted(fx)
    snapshot(fx, entry(att["key"]))
    ok(fx["u"]["OWNER-A"], "provider_policy_set", company_id=fx["A"], allowed_providers=[], allowed_categories=[],
       max_calls_per_task=1)
    w = ok(fx["u"]["USER-A"], "worklist", company_id=fx["A"])
    assert [p["proposal_id"] for p in w["pending_approvals"]] == [pending["proposal_id"]]
    assert w["snapshot"]["age_seconds"] >= 0
    assert ok(fx["u"]["USER-A"], "proposal_history", company_id=fx["A"], proposal_id=att["proposal_id"])["status"] == \
        "VERIFIED_POSTED"
    assert ok(fx["u"]["USER-A"], "provider_policy_get", company_id=fx["A"])["allowed_providers"] == []


def test_tasks_are_isolated_and_terminal_runs_are_immutable(users):
    sx = skill_company(users)
    t = task(sx)
    res = run_once(relay(sx), sx["A"], t, MockA())
    b = create_self(sx["u"]["OWNER-B"], "CO-B Skills Synthetic")
    assert code(sx["u"]["OWNER-B"], "task_get", company_id=b, task_id=t) == "E-NOT-FOUND"
    assert code(sx["u"]["OWNER-B"], "skill_delta", company_id=b, skill_version_id=sx["skill"]) == "E-NOT-FOUND"
    from .fixtures import app_tx
    with app_tx(user=sx["u"]["USER-A"], company=sx["A"]) as conn:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            conn.execute("UPDATE tfai_task_run SET status = 'RUNNING', ended_at = NULL WHERE id = %s", [res["run_id"]])
    with app_tx(user=sx["u"]["USER-A"], company=sx["A"]) as conn:  # a SKILL-origin proposal needs a real run
        with pytest.raises(psycopg.Error):
            conn.execute("INSERT INTO tfai_proposal (company_id, kind, status, current_version_no, created_by, origin, "
                         "origin_run_id) VALUES (%s, 'EXPENSE', 'PROPOSED', 1, %s, 'SKILL', %s)",
                         [sx["A"], sx["u"]["USER-A"].pk, uuid.uuid4()])
    assert code(sx["u"]["USER-A"], "skill_draft", company_id=sx["A"], template_key="EVIDENCE_FIELDS_V1") == "E-SKILL-SPEC"
