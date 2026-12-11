"""B-17 task checkpoints and the Owner provider switch (FSD 0.3 FC-08.09, 08.10, §4.9; T09-01, T09-02,
T09-04.2, T09-05, T09-06, T09-08, T09-11, T09-19). MOCK_A and MOCK_B only; synthetic companies."""
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .mcp import call, code, ok
from .test_b03_membership import grant
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_b06_proposals import LINES
from .test_b10_skills import relay, result, run_row, skill_company, start, task, task_exc, task_row
from .test_h1_sources import register
from skills.adapters import MockA, MockB
from skills.runner import run_once


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b17")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "USER-X", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


def switch(sx, t, provider="MOCK_B", who=None):
    who = who or sx["owner"]
    return call(who, "task_switch_provider", company_id=sx["A"], task_id=t, provider=provider)


def checkpoints(t):
    return super_sql("SELECT version_no, epoch, pinned, items FROM tfai_task_checkpoint WHERE task_id = %s ORDER BY version_no",
                     [t])


def epoch_of(t):
    return super_sql("SELECT epoch, checkpoint_version FROM tfai_task WHERE id = %s", [t])[0]


# ---------------------------------------------------------------- FC-08.09 switch (T09-01, T09-05, T09-19)
@pytest.mark.tid("T09-01", "T09-05", "T09-19")
def test_switch_terminalizes_the_running_run_and_the_new_provider_runs_only_when_started(users):
    sx = skill_company(users, max_calls=5)
    u, a = sx["u"], sx["A"]
    t = task(sx)
    s = start(sx, t)  # a MOCK_A run is RUNNING
    before = task_row(t)[1:3]
    assert code(u["USER-A"], "task_switch_provider", company_id=a, task_id=t, provider="MOCK_B") == "E-AUTH-ROLE"
    assert code(u["CPA-A"], "task_switch_provider", company_id=a, task_id=t, provider="MOCK_B") == "E-AUTH-ROLE"
    sw = switch(sx, t)
    assert sw["ok"] and sw["status"] == "PAUSED_FOR_HANDOFF" and sw["epoch"] == 2 and sw["current_run_id"] is None
    # T09-19: the switch transaction terminalized the run before epoch + 1
    assert run_row(s["run_id"])[:2] == ("REJECTED_STALE", "SWITCHED")
    assert super_sql("SELECT epoch FROM tfai_task_run WHERE id = %s", [s["run_id"]])[0][0] == 1
    late = result(sx, s)
    assert late["ok"] is False and late["code"] == "E-EPOCH-STALE"
    assert [r["provider"] for r in sw["runs"]] == ["MOCK_A"]  # no MOCK_B run until explicitly started
    # T09-01: checkpoint persisted with pinned versions
    cps = checkpoints(t)
    assert [(c[0], c[1]) for c in cps] == [(1, 2)]
    pinned = cps[0][2]
    assert pinned["provider"] == "MOCK_B" and pinned["from_provider"] == "MOCK_A"
    assert pinned["skill_version_id"] == sx["skill"] and pinned["policy_version_no"] == 1 and pinned["skill_spec_sha256"]
    assert sw["checkpoint"]["version_no"] == 1 and len(sw["checkpoint"]["items"]) == len(sx["lines"])
    # T09-05: budget counters are not reset by the switch
    assert task_row(t)[1:3] == before
    # the pinned provider is the one a new run uses; another is refused
    assert code(u["USER-A"], "task_run_start", company_id=a, task_id=t, provider="MOCK_A") == "E-POL-PROVIDER"
    b = MockB()
    res = run_once(relay(sx), a, t, b)
    assert res["accepted"] is True and res["run_status"] == "SUCCEEDED" and b.calls == 1
    runs = ok(u["USER-A"], "task_get", company_id=a, task_id=t)["runs"]
    assert [(r["provider"], r["epoch"], r["status"]) for r in runs] == [("MOCK_A", 1, "REJECTED_STALE"),
                                                                       ("MOCK_B", 2, "SUCCEEDED")]
    assert task_row(t)[1] == before[0] + 1
    assert switch(sx, t)["code"] == "E-STATE-TRANSITION"  # a finished task is not switched


# ---------------------------------------------------------------- stale writes (T09-02)
@pytest.mark.tid("T09-02")
def test_a_result_carrying_an_old_epoch_is_rejected_and_audited(users):
    sx = skill_company(users)
    u, a = sx["u"], sx["A"]
    t = task(sx)
    s = start(sx, t)
    switch(sx, t)
    s2 = start(sx, t, provider="MOCK_B")
    assert s2["epoch"] == 2
    out = MockA().invoke(s2["request"])["output"]
    # the new run's ID with the old epoch, and the old run with its own (old) epoch
    for run_id, epoch in ((s2["run_id"], 1), (s["run_id"], 1)):
        assert code(u["USER-A"], "task_run_result", company_id=a, run_id=run_id, epoch=epoch, output=out) == "E-EPOCH-STALE"
    deny = super_sql("SELECT subject_ref FROM tfai_audit_event WHERE company_id = %s AND action = 'DENY_TASK_RUN_RESULT' "
                     "AND detail->>'code' = 'E-EPOCH-STALE' ORDER BY id", [a])
    assert [d[0] for d in deny] == [f"run:{s2['run_id']}", f"run:{s['run_id']}"]
    assert run_row(s2["run_id"])[0] == "RUNNING" and super_sql(
        "SELECT count(*) FROM tfai_proposal WHERE company_id = %s AND origin = 'SKILL'", [a])[0][0] == 0
    # the epoch moves only with a checkpoint, never directly
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_task SET epoch = epoch + 1 WHERE id = %s", [t])
    with pytest.raises(psycopg.Error, match="permission denied"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_task_checkpoint SET items = '[]' WHERE task_id = %s", [t])


# ---------------------------------------------------------------- policy refusal (T09-04.2)
@pytest.mark.tid("T09-04.2")
def test_switch_to_a_provider_outside_the_policy_changes_nothing(users):
    sx = skill_company(users, owner="OWNER-B", providers=("MOCK_A",))  # CO-B permits MOCK_A only
    t = task(sx)
    s = start(sx, t)
    b = MockB()
    before = (epoch_of(t), task_row(t), checkpoints(t))
    assert switch(sx, t, "MOCK_B")["code"] == "E-POL-PROVIDER"
    assert switch(sx, t, "OPENAI")["code"] == "E-PAID-DISABLED"
    assert switch(sx, t, "NOT_A_PROVIDER")["code"] == "E-POL-PROVIDER"
    assert (epoch_of(t), task_row(t), checkpoints(t)) == before and before[2] == []
    assert run_row(s["run_id"])[0] == "RUNNING" and b.calls == 0
    assert result(sx, s)["accepted"] is True  # the running run is unaffected


# ---------------------------------------------------------------- revalidation (T09-06)
def july_line(sx, description="Synthetic SOFTWARE licence"):
    o, a = sx["owner"], sx["A"]
    acct = super_sql("SELECT id FROM tfai_account WHERE company_id = %s", [a])[0][0]
    smap = super_sql("SELECT id FROM tfai_csv_mapping WHERE company_id = %s AND kind = 'STATEMENT'", [a])[0][0]
    src = register(o, a, csv_bytes(("date", "description", "amount", "ref"), [("2026-07-02", description, "-25.00", "")]),
                   f"s-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    st = ok(o, "statement_import", company_id=a, source_id=src, account_id=str(acct), mapping_id=str(smap),
            period_start="2026-07-01", period_end="2026-07-31", opening="25.00", closing="0.00")["statement_id"]
    return str(super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0]), src


@pytest.mark.tid("T09-06")
def test_unverified_checkpoint_items_are_revalidated_before_use(users):
    sx = skill_company(users)
    u, a = sx["u"], sx["A"]
    line2, src2 = july_line(sx)
    lines = [sx["lines"][0], line2]
    t1, t2 = task(sx, lines=lines), task(sx, lines=lines)
    ex = ok(u["USER-A"], "exception_raise", company_id=a, subject_type="SOURCE", subject_id=src2, code="BANK_DETAIL_CHANGE",
            note="synthetic: payee bank details changed")
    for t in (t1, t2):
        items = switch(sx, t)["checkpoint"]["items"]
        by_line = {i["line_id"]: (i["verified"], i["reason"]) for i in items}  # task items are kept in id order
        assert by_line == {lines[0]: (True, None), line2: (False, "SOURCE_HIGH_EXCEPTION")}
    # t1: the item still fails revalidation and is not sent
    b = MockB()
    r1 = run_once(relay(sx), a, t1, b)
    assert r1["accepted"] is True and len(r1["proposals"]) == 1
    assert len(b.captured[0]["inputs"]["lines"]) == 1
    assert r1["checkpoint_version"] == 1 and r1["revalidation"] == [
        {"line_id": line2, "result": "EXCLUDED", "reason": "SOURCE_HIGH_EXCEPTION"}]
    # t2: the exception is resolved, the item revalidates and is used; the result references it
    ok(u["OWNER-A"], "exception_resolve", company_id=a, exception_id=ex["exception_id"], reason="verified by phone",
       evidence="synthetic call note")
    r2 = run_once(relay(sx), a, t2, MockB())
    assert r2["accepted"] is True and len(r2["proposals"]) == 2
    assert r2["revalidation"] == [{"line_id": line2, "result": "REVALIDATED", "reason": None}]
    stored = super_sql("SELECT checkpoint_version, revalidation FROM tfai_task_run WHERE id = %s", [r2["run_id"]])[0]
    assert stored == (1, r2["revalidation"])


# ---------------------------------------------------------------- unrelated records (T09-08, T09-11)
@pytest.mark.tid("T09-08")
def test_switch_leaves_an_approved_proposal_unchanged(users):
    sx = skill_company(users)
    u, a = sx["u"], sx["A"]
    t = task(sx)
    assert run_once(relay(sx), a, t, MockA(mode="malformed"))["run_status"] == "FAILED"  # task paused, unfinished
    line = sx["lines"][0]
    ev = ok(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    lines = [dict(LINES[0], amount="25.00"), dict(LINES[1], amount="25.00")]
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
           content={"entry_date": "2026-06-01", "memo": "Synthetic chair", "lines": lines})
    p = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p = ok(u["USER-A"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    d = ok(sx["owner"], "proposal_decide", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
           version_no=p["version_no"], content_sha256=p["content_sha256"], decision="APPROVE")
    snap = lambda: super_sql("SELECT p.status, p.current_version_no, p.lock_version, c.superseded_at, c.consumed_at "  # noqa: E731
                             "FROM tfai_proposal p JOIN tfai_confirmation c ON c.proposal_id = p.id WHERE p.id = %s",
                             [d["proposal_id"]])
    before = snap()
    assert before[0][0] == "APPROVED_PENDING_POSTING"
    assert switch(sx, t)["ok"]
    assert snap() == before


@pytest.mark.tid("T09-11")
def test_provider_outage_fails_the_run_and_writes_no_partial_result(users):
    sx = skill_company(users)
    u, a = sx["u"], sx["A"]
    t0 = task(sx)
    first = run_once(relay(sx), a, t0, MockA())
    assert first["accepted"] is True
    prior = sorted(str(r[0]) for r in super_sql("SELECT id FROM tfai_proposal WHERE company_id = %s", [a]))
    t = task(sx)
    switch(sx, t)
    res = run_once(relay(sx), a, t, MockB(mode="outage"))
    assert res["accepted"] is False and res["run_status"] == "FAILED" and res["reason"] == "PROVIDER"
    assert run_row(res["run_id"])[:2] == ("FAILED", "PROVIDER_UNAVAILABLE")
    assert task_row(t)[0] == "PAUSED_FOR_HANDOFF" and ("RUN_FAILED", "LOW") in task_exc(t)
    assert sorted(str(r[0]) for r in super_sql("SELECT id FROM tfai_proposal WHERE company_id = %s", [a])) == prior
    for pid in prior:  # prior records stay viewable
        assert ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=pid)["status"] == "PROPOSED"
    assert ok(u["USER-A"], "task_get", company_id=a, task_id=t0)["status"] == "COMPLETED"
