"""B-23 manual AI provider (docs/design/TFAI_B23_Manual_Provider_Spec.md M-01…M-08). Synthetic data only;
the 'external AI' is MockA's deterministic output relayed as an uploaded JSON source."""
import datetime
import json
import uuid

import pytest

from skills.adapters import MockA

from .conftest import super_sql
from .fixtures import make_user
from .mcp import call, code, ok
from .test_b03_membership import grant
from .test_b10_skills import CATS, now_db, set_clock, skill_company, start, task
from .test_h1_sources import register


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b23")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "USER-X")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    return {"u": u}


@pytest.fixture(autouse=True)
def real_clock():
    yield
    super_sql("DELETE FROM tfai_clock_override")


@pytest.fixture
def mx(users):
    return skill_company(users, providers=("MOCK_A", "MANUAL"))


def response_source(mx, started, who="USER-A", output=None, raw=None):
    body = raw if raw is not None else json.dumps(output or MockA().invoke(started["request"])["output"]).encode()
    return register(mx["u"][who], mx["A"], body, f"ai-response-{uuid.uuid4().hex[:6]}.json", "text/plain")["source_id"]


def manual_result(mx, started, source, who="USER-A", epoch=None):
    return call(mx["u"][who], "task_run_result_manual", company_id=mx["A"], run_id=started["run_id"],
                epoch=started["epoch"] if epoch is None else epoch, source_id=source)


def run_state(rid):
    return super_sql("SELECT status, failure_code, response_source_id::text FROM tfai_task_run WHERE id = %s", [rid])[0]


@pytest.mark.tid("T08-01")
def test_m01_m03_manual_runs_need_the_policy_and_get_the_masked_payload_and_a_longer_lease(users, mx):
    t = task(mx)
    s = start(mx, t, provider="MANUAL")
    lease = datetime.datetime.fromisoformat(s["lease_expires_at"])
    started = super_sql("SELECT started_at FROM tfai_task_run WHERE id = %s", [s["run_id"]])[0][0]
    assert lease - started == datetime.timedelta(minutes=30)
    assert s["request"]["inputs"]["lines"] and "company_id" not in json.dumps(s["request"])
    other = skill_company(users)  # policy without MANUAL
    assert code(other["u"]["USER-A"], "task_run_start", company_id=other["A"], task_id=task(other),
                provider="MANUAL") == "E-POL-PROVIDER"


@pytest.mark.tid("T08-01", "T08-02")
def test_m04_m07_a_relayed_response_is_processed_by_the_same_result_guards(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)
    res = manual_result(mx, s, src)
    assert res["ok"] and res["accepted"] is True and res["run_status"] == "SUCCEEDED", res
    assert run_state(s["run_id"]) == ("SUCCEEDED", None, src)
    props = super_sql("SELECT status, origin FROM tfai_proposal WHERE origin_run_id = %s", [s["run_id"]])
    assert props and all(p == ("PROPOSED", "SKILL") for p in props)
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'RUN_MANUAL_RESPONSE' AND detail->>'source_id' = %s",
                     [src])[0][0] == 1
    assert code(mx["u"]["USER-A"], "task_run_result_manual", company_id=mx["A"], run_id=s["run_id"], epoch=s["epoch"],
                source_id=src) in ("E-RUN-STALE", "E-RUN-MANUAL-SOURCE")  # terminal run, used source


@pytest.mark.tid("T08-02")
def test_m04_each_result_tool_takes_only_its_own_kind_of_run(mx):
    s = start(mx, task(mx), provider="MANUAL")
    out = MockA().invoke(s["request"])["output"]
    assert code(mx["u"]["USER-A"], "task_run_result", company_id=mx["A"], run_id=s["run_id"], epoch=s["epoch"],
                output=out) == "E-RUN-MANUAL"
    m = start(mx, task(mx), provider="MOCK_A")
    assert manual_result(mx, m, response_source(mx, m))["code"] == "E-RUN-MANUAL"
    assert run_state(s["run_id"])[0] == "RUNNING" and run_state(m["run_id"])[0] == "RUNNING"


@pytest.mark.tid("T08-02")
def test_m05_the_response_source_must_be_the_initiators_verbatim_fresh_unused_upload(mx):
    t1 = task(mx)
    early = register(mx["u"]["USER-A"], mx["A"], b'{"drafts": []}', f"early-{uuid.uuid4().hex[:6]}.json", "text/plain")["source_id"]
    s = start(mx, t1, provider="MANUAL")
    by_other = response_source(mx, s, who="CPA-A")
    masked = register(mx["u"]["USER-A"], mx["A"], f"%PDF synthetic {uuid.uuid4().hex}".encode(), "resp.pdf",
                      "application/pdf", text='{"drafts": []}')["source_id"]  # AI-read text, not the bytes
    for src in (early, by_other, masked, str(uuid.uuid4())):
        assert manual_result(mx, s, src)["code"] in ("E-RUN-MANUAL-SOURCE", "E-NOT-FOUND"), src
    assert run_state(s["run_id"])[0] == "RUNNING"
    good = response_source(mx, s)
    assert manual_result(mx, s, good)["accepted"] is True
    s2 = start(mx, task(mx), provider="MANUAL")
    assert manual_result(mx, s2, good)["code"] == "E-RUN-MANUAL-SOURCE"  # one response, one run


@pytest.mark.tid("T08-02")
def test_m06_text_that_is_not_a_json_object_fails_the_run(mx):
    s = start(mx, task(mx), provider="MANUAL")
    res = manual_result(mx, s, response_source(mx, s, raw=b"Sure! Here are the categories: office"))
    assert res["accepted"] is False and res["run_status"] == "FAILED" and res["reason"] == "SKILL_OUTPUT_INVALID"


@pytest.mark.tid("T09-14", "T09-17")
def test_m07_policy_change_and_lease_expiry_apply_to_manual_runs(mx):
    s = start(mx, task(mx), provider="MANUAL")
    src = response_source(mx, s)
    ok(mx["owner"], "provider_policy_set", company_id=mx["A"], allowed_providers=["MOCK_A"], allowed_categories=CATS,
       max_calls_per_task=3)
    res = manual_result(mx, s, src)
    assert (res["run_status"], res["reason"]) == ("REJECTED_STALE", "POLICY")
    ok(mx["owner"], "provider_policy_set", company_id=mx["A"], allowed_providers=["MOCK_A", "MANUAL"],
       allowed_categories=CATS, max_calls_per_task=3)
    s2 = start(mx, task(mx), provider="MANUAL")
    src2 = response_source(mx, s2)
    set_clock(now_db() + datetime.timedelta(minutes=30, seconds=1))
    res2 = manual_result(mx, s2, src2)
    assert (res2["run_status"], res2["reason"]) == ("ABANDONED", "LEASE_EXPIRED")
