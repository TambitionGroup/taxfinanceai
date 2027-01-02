"""WP-07: the work task that one AI host hands to another, the write control, steps outside the system, the Skill packages of the hosts, the
instructions as versions and the contract of every tool (FU-6, FU-12, FU-22, FU-23; AT-062, AT-064, V-17; TFAI-DEC-R1B-002; banking 0044,
schema head 58). Two hosts are two connections of one user. Synthetic data only."""
import hashlib
import json
import secrets
import threading
import uuid

import psycopg
import pytest

from .b19_world import LINES, Books
from .conftest import super_sql  # noqa: F401  (the cluster of the module)
from .test_wui_setup import _functions, _head
from .test_wp05_chain import csv_import
from .test_wp05_match import world
from .test_wp05_supplier import doc, val

SKILLS = ("DOCUMENT_INTAKE_V1", "MAIL_INTAKE_V1", "PAYROLL_RUN_V1", "RECONCILE_MONTH_V1", "STATEMENT_INTAKE_V1", "YEAR_END_CPA_V1")
NOTES = {"done": ["Read the first bill"], "pending": ["Second bill"], "assumptions": [], "unconfirmed": ["The date of bill 2"], "open_issues": [], "evidence": ["Page 1 line 10"]}


class Host:
    """One AI host: a connection of its own, always for one company."""

    def __init__(self, w, name, co="A"):
        self.i, self.name, self.bk = w["inst"], name, w[co]
        sub = hashlib.sha256(f"wp07:{name}:{secrets.token_hex(8)}".encode()).hexdigest()
        cid = self.i.sql("INSERT INTO tfai_connection (user_id, provider, subject_sha256) VALUES (%s, 'TEST', %s) RETURNING id", [self.bk.owner["id"], sub])[0][0]
        self.cred = {"user_id": str(self.bk.owner["id"]), "connection_id": str(cid)}

    def raw(self, tool, **p):
        with psycopg.connect(self.i.app_dsn(), autocommit=True) as c:
            return self.run(c, tool, **p)

    def run(self, c, tool, **p):
        return c.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)", [tool, json.dumps(self.cred), json.dumps({"company_id": self.bk.cid, **p}, default=str)]).fetchone()[0]

    def __call__(self, tool, **p):
        r = self.raw(tool, **p)
        assert r.get("ok") is True, (tool, r)
        return r

    def no(self, tool, **p):
        r = self.raw(tool, **p)
        assert r.get("ok") is False, (tool, r)
        return r["code"], r.get("reason")

    def start(self, t):
        return self("task_run_start", task_id=t["task_id"], task_version=t["task_version"], host_label=self.name)

    def write(self, t, tool, key=None, **p):
        """A write inside the task; the new task version goes back into ``t``."""
        r = self(tool, task_id=t["task_id"], task_version=t["task_version"], idempotency_key=key or uuid.uuid4().hex, **p)
        t["task_version"] = r["task_version"]
        return r


def web(w, tool, co="A", **p):
    return w["inst"].web_call(w[co].owner, tool, company_id=w[co].cid, **p)


def event(bk, n):
    """A confirmed expense event of one bank line: what a proposal can rest on."""
    day = f"2026-05-{n:02d}"
    bal = 1_000_000 - 12_000 * n  # goes on from the statement of 30 April
    _, st = csv_import(bk, bk.acct, day, day, [(day, f"Synthetic chair {n}", "-120.00")], f"{bal / 100:.2f}", f"{(bal - 12000) / 100:.2f}")
    assert st.get("ok"), st
    line = str(bk.i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st["statement_id"]])[0][0])
    return bk.i.ok(bk.usr, "event_confirm", company_id=bk.cid, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"], day


def proposal(ev, memo="Synthetic chair"):
    return dict(kind="EXPENSE", economic_event_id=ev[0], content={"entry_date": ev[1], "memo": memo, "lines": LINES})


@pytest.fixture(scope="module")
def hw(request, tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, request.module.__name__.rsplit("_", 1)[-1])  # test_wp07_hosts.py uses the fixture too
    w = {"inst": inst, "A": Books(inst, "HA"), "B": Books(inst, "HB")}
    for co in ("A", "B"):
        w[co].approved("2026-04-30")  # brings the synthetic chart of accounts
        w[co].n = 0
    w["events"] = [event(w["A"], n) for n in range(1, 13)]
    w["claude"], w["gpt"] = Host(w, "Claude"), Host(w, "ChatGPT")
    r = web(w, "skill_release_activate")
    assert r["ok"] and {s["key"]: s["result"] for s in r["skills"]} == dict.fromkeys(SKILLS, "ACTIVATED"), r
    yield w


def new(w, purpose="Reconcile a synthetic month", skill="RECONCILE_MONTH_V1", host="claude", **p):
    return w[host]("task_create", purpose=purpose, skill_key=skill, **p)


def running(w, host="claude", **p):
    t = new(w, host=host, **p)
    return w[host].start(t)


def bill(w, co="A", supplier="Synthetic Supplier", name=None):
    """A verified PDF bill, and what a host reads from it."""
    bk = w[co]
    data = f"%PDF-1.4 synthetic bill {uuid.uuid4().hex}".encode()
    sid = bk.i.register(bk.usr, bk.cid, data, name or f"bill-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp = bk.i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1", [sid])[0][0]
    return sid, dict(source_id=sid, copy_file_id=cp, host="claude", model="synthetic-model-1", observed_sha256=hashlib.sha256(data).hexdigest(),
                     classification={"kind": "RECEIPT", "evidence": ["supplier header"]},
                     values=[val(k, v, 10 + n) for n, (k, v) in enumerate(doc(supplier, "113.00", "2026-05-20"))])


def clock(w, sql):
    """Move the end of the time of a task; the clock of the instance stays."""
    w["inst"].sql(sql)


def expire(w, t):
    w["inst"].sql("UPDATE tfai_work_task SET deadline_at = now() - interval '1 second' WHERE id = %s", [t["task_id"]])


def output(w, t):
    """What the Skill RECONCILE_MONTH_V1 gives at the end."""
    out = {"months": [], "problems": []}
    schema = t["skill_package"]["output_schema"]["properties"]["months"]
    if schema.get("minItems"):
        out["months"] = [{"account_id": w["A"].acct, "month": "2026-05", "state": schema["items"]["properties"]["state"]["enum"][0], "unexplained": "0.00"}]
    return out


# ---------------------------------------------------------------- Skills (SKL-001, SKL-002, SKL-005, SKL-008; AT-064)
@pytest.mark.req("SKL-001")
@pytest.mark.req("SKL-002")
def test_the_packages_of_the_release_are_tested_and_active_once(hw):
    rows = hw["inst"].sql("SELECT v.skill_key, v.status, t.passed, t.spec_sha256 = v.spec_sha256, jsonb_array_length(t.cases) FROM tfai_skill_version v JOIN tfai_skill_test t ON t.skill_version_id = v.id "
                          "WHERE v.company_id = %s ORDER BY 1", [hw["A"].cid])
    assert [r[:4] for r in rows] == [(k, "ACTIVE", True, True) for k in SKILLS] and all(r[4] >= 8 for r in rows)
    again = web(hw, "skill_release_activate")
    assert {s["result"] for s in again["skills"]} == {"KEPT"} and len(again["skills"]) == len(SKILLS)
    listed = hw["claude"]("skill_template_list")["templates"]
    pack = {t["key"]: t for t in listed if t["key"] in SKILLS}
    assert set(pack) == set(SKILLS)


@pytest.mark.req("SKL-002")
@pytest.mark.req("SKL-008")
def test_an_ai_host_can_write_a_skill_but_not_activate_it(hw):
    c = hw["claude"]
    assert c.no("skill_release_activate")[0] == "E-USER-ACTION-REQUIRED"
    d = c("skill_draft", template_key="PAYROLL_RUN_V1", instructions="Work through the pay period in the given order.", budget={"calls": 50})
    assert d["status"] == "DRAFT" and d["spec"]["budget"] == {"calls": 50, "retries": 5, "minutes": 120}
    delta = c("skill_delta", skill_version_id=d["skill_version_id"])["delta_sha256"]
    act = dict(skill_version_id=d["skill_version_id"], delta_sha256=delta)
    assert c.no("skill_activate", **act)[0] == "E-USER-ACTION-REQUIRED"
    assert web(hw, "skill_activate", **act)["code"] == "E-SKILL-TEST"  # not tested yet
    t = c("skill_test", skill_version_id=d["skill_version_id"])
    assert t["passed"] and {x["case"] for x in t["cases"]} >= {"FIELDS", "TOOLS_EXIST", "VALIDATORS_EXIST", "NOT_WIDER_THAN_RELEASE", "TEXT", "SAMPLES_BOTH_WAYS"}
    assert c.no("skill_activate", **act)[0] == "E-USER-ACTION-REQUIRED"
    r = web(hw, "skill_activate", **act)
    assert r["ok"] and r["status"] == "ACTIVE"
    kept = {s["key"]: s["result"] for s in web(hw, "skill_release_activate")["skills"]}
    assert kept["PAYROLL_RUN_V1"] == "KEPT"  # the user's own narrower version of the same package stays


@pytest.mark.req("SKL-008")
def test_a_wider_or_broken_package_does_not_pass(hw):
    c = hw["claude"]
    tools = c("skill_list")
    assert tools
    wide = c("skill_draft", template_key="PAYROLL_RUN_V1", tools=["worklist", "reset_confirm"])
    r = c("skill_test", skill_version_id=wide["skill_version_id"])
    assert not r["passed"] and [x["detail"] for x in r["cases"] if not x["passed"]] == ["tools"]
    none = c("skill_test", skill_version_id=c("skill_draft", template_key="PAYROLL_RUN_V1", tools=["worklist", "no_such_tool"])["skill_version_id"])
    assert "TOOLS_EXIST" in {x["case"] for x in none["cases"] if not x["passed"]}
    sample = c("skill_draft", template_key="PAYROLL_RUN_V1", tests=[{"name": "said to be right", "valid": True, "output": {"x": 1}}])
    r = c("skill_test", skill_version_id=sample["skill_version_id"])
    assert not r["passed"] and [x["case"] for x in r["cases"] if not x["passed"]] == ["SAMPLE said to be right"]
    d = c("skill_delta", skill_version_id=sample["skill_version_id"])["delta_sha256"]
    assert web(hw, "skill_activate", skill_version_id=sample["skill_version_id"], delta_sha256=d)["code"] == "E-SKILL-TEST"
    assert c.no("skill_draft", template_key="PAYROLL_RUN_V1", budget={"calls": 99999})[0] == "E-SKILL-SPEC"
    assert c.no("skill_draft", template_key="PAYROLL_RUN_V1", instructions="")[0] == "E-SKILL-SPEC"


@pytest.mark.req("SKL-005")
def test_no_task_without_an_active_skill_and_no_tool_outside_it(hw):
    c = hw["claude"]
    assert c.no("task_create", purpose="x", skill_key="NO_SUCH_SKILL")[0] == "E-SKILL-INACTIVE"
    assert Host(hw, "Claude", "B").no("task_create", purpose="x", skill_key="RECONCILE_MONTH_V1")[0] == "E-SKILL-INACTIVE"  # company B has not activated it
    t = running(hw)
    assert c.no("task_checkpoint", task_id=t["task_id"], task_version=t["task_version"], checkpoint=NOTES, state="DONE", outcome="x", output={"months": "all"}) == ("E-SKILL-OUTPUT", None)
    r = c.raw("reference_register", task_id=t["task_id"], task_version=t["task_version"], idempotency_key="k-outside-1")
    assert (r["code"], r["reason"]) == ("E-SKILL-TOOL", "NOT_IN_SKILL")
    c("task_cancel", task_id=t["task_id"], task_version=t["task_version"])


# ---------------------------------------------------------------- the handover (AI-018 to AI-023, AT-062, V-17)
@pytest.mark.req("AI-018")
@pytest.mark.req("AI-019")
def test_a_task_goes_from_claude_to_chatgpt_with_nothing_but_the_task(hw):
    c, g = hw["claude"], hw["gpt"]
    ev = hw["events"][0]
    src, _ = bill(hw)
    t = running(hw, purpose="Reconcile May and propose the missing entries", source_ids=[src])
    assert t["state"] == "RUNNING" and t["host_label"] == "Claude" and t["skill_package"]["instructions"]
    p = c.write(t, "proposal_create", **proposal(ev))
    c("task_checkpoint", task_id=t["task_id"], task_version=t["task_version"], checkpoint=NOTES, cost="0.12 USD")
    old = t["task_version"]
    # the other host knows only the number of the task
    seen = g("task_get", task_id=t["task_id"])
    assert seen["checkpoint"] == NOTES and seen["purpose"].startswith("Reconcile May") and seen["budget"]["cost"] == "0.12 USD"
    assert [(r["object_type"], r["object_id"], r["state"]) for r in seen["records"]] == [("PROPOSAL", p["proposal_id"], "PROPOSED")]
    assert [(s["source_id"], s["current"]) for s in seen["sources"]] == [(src, True)] and seen["company"]["company_id"] == hw["A"].cid
    s = g("task_switch_provider", task_id=t["task_id"], task_version=seen["task_version"], host_label="ChatGPT")
    assert s["host_label"] == "ChatGPT" and s["task_version"] == seen["task_version"] + 1 and s["checkpoint"] == NOTES
    assert s["budget"]["calls_used"] == 1 and s["records"][0]["needs_check"]
    # a late write of the first host is refused, by its version, and stays on record with its name
    assert c.no("proposal_create", task_id=t["task_id"], task_version=old, idempotency_key="late-write-1", **proposal(hw["events"][1])) == ("E-TASK-STALE", "VERSION")
    a = hw["inst"].sql("SELECT detail::text FROM tfai_audit_event WHERE action = 'TASK_STALE_REJECTED' ORDER BY id DESC LIMIT 1")[0][0]
    assert "Claude" in a and '"VERSION"' in a
    # the open record has to be looked at first, then the second host works on
    v = {"task_id": s["task_id"], "task_version": s["task_version"]}
    lock = s["records"][0]["object_version"]
    assert g.no("proposal_validate", **v, idempotency_key="check-first-1", proposal_id=p["proposal_id"], lock_version=lock) == ("E-DEP-STALE", "CHECK_NEEDED")
    k = g("task_checkpoint", **v, checkpoint=NOTES, checked_records=[p["proposal_id"]])
    assert not k["records"][0]["needs_check"]
    v["task_version"] = k["task_version"]
    r = g.write(v, "proposal_validate", proposal_id=p["proposal_id"], lock_version=lock)
    assert r["status"] == "VALIDATED", r["problems"]
    d = g("task_checkpoint", **v, checkpoint=NOTES, state="DONE", outcome="May is reconciled", output=output(hw, s))
    assert d["state"] == "DONE" and hw["inst"].sql("SELECT status FROM tfai_proposal WHERE id = %s", [p["proposal_id"]]) == [("VALIDATED",)]
    h = g("task_get", task_id=t["task_id"])["history"]
    assert [(e["event"], e["host_label"]) for e in h] == [("CREATED", None), ("STARTED", "Claude"), ("CHECKPOINT", "Claude"), ("SWITCHED", "ChatGPT"), ("CHECKPOINT", "ChatGPT"), ("DONE", "ChatGPT")]


@pytest.mark.req("AI-021")
def test_a_write_and_a_stop_in_both_orders(hw):
    """V-17: the stop and the write wait for one lock. The write first: it stays, and the stop raises the version of what it made. The
    stop first: the write is refused."""
    c, g = hw["claude"], hw["gpt"]
    for first, ev in (("write", hw["events"][2]), ("stop", hw["events"][3])):
        t = running(hw)
        got = {}
        w = dict(task_id=t["task_id"], task_version=t["task_version"], idempotency_key=f"race-{first}-1", **proposal(ev))
        with psycopg.connect(hw["inst"].app_dsn()) as one:
            if first == "write":
                got["write"] = c.run(one, "proposal_create", **w)
                other = threading.Thread(target=lambda: got.update(stop=web(hw, "task_cancel", task_id=t["task_id"])))
            else:
                got["stop"] = g.run(one, "task_cancel", task_id=t["task_id"], task_version=t["task_version"])
                other = threading.Thread(target=lambda: got.update(write=c.raw("proposal_create", **w)))
            other.start()
            other.join(0.7)
            assert other.is_alive()  # waits for the first
            one.commit()
        other.join(20)
        assert got["stop"]["ok"] and got["stop"]["state"] == "CANCELLED", got
        n = hw["inst"].sql("SELECT count(*) FROM tfai_proposal WHERE economic_event_id = %s", [ev[0]])[0][0]
        if first == "write":
            assert got["write"]["ok"] and n == 1
            assert got["stop"]["records"][0]["object_version"] == got["write"]["lock_version"] + 1
        else:
            assert (got["write"]["code"], got["write"]["reason"], n) == ("E-TASK-STALE", "CANCELLED", 0)


@pytest.mark.req("AI-021")
@pytest.mark.req("AI-023")
def test_a_task_past_its_time_takes_no_write_and_keeps_what_it_made(hw):
    c = hw["claude"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][4]))
    expire(hw, t)
    assert c.no("proposal_create", task_id=t["task_id"], task_version=t["task_version"], idempotency_key="too-late-1", **proposal(hw["events"][5])) == ("E-TASK-STALE", "TIMED_OUT")
    assert hw["inst"].sql("SELECT state, ended_at IS NOT NULL FROM tfai_work_task WHERE id = %s", [t["task_id"]]) == [("TIMED_OUT", True)]  # the refusal kept the record
    # a stale proposal version from before the time-out is refused; the present one works without a task
    assert c.no("proposal_validate", proposal_id=p["proposal_id"], lock_version=p["lock_version"])[0] == "E-VER-STALE"
    assert c("proposal_validate", proposal_id=p["proposal_id"], lock_version=p["lock_version"] + 1)["status"] == "VALIDATED"
    # another attempt, which counts
    now = c("task_get", task_id=t["task_id"])
    r = c("task_restart", task_id=t["task_id"], task_version=now["task_version"])
    assert r["state"] == "OPEN" and r["budget"]["retries_used"] == 1
    assert c.no("proposal_create", task_id=t["task_id"], task_version=r["task_version"], idempotency_key="not-open-1", **proposal(hw["events"][5])) == ("E-TASK-STALE", "NOT_RUNNING")
    s = c.start(r)
    c("task_cancel", task_id=s["task_id"], task_version=s["task_version"], reason="Not needed any more")
    log = {x for x, in hw["inst"].sql("SELECT DISTINCT code FROM tfai_event_log WHERE company_id = %s AND code LIKE 'WORK_%%'", [hw["A"].cid])}
    assert log - {"WORK_TASK_DONE"} == {"WORK_TASK_CREATED", "WORK_TASK_TIMED_OUT", "WORK_TASK_CANCELLED"}


@pytest.mark.req("AI-020")
@pytest.mark.req("AI-030")
def test_the_same_write_twice_is_done_once(hw):
    c = hw["claude"]
    t = running(hw)
    ev = hw["events"][5]
    call = dict(task_id=t["task_id"], task_version=t["task_version"], idempotency_key="same-key-0001", **proposal(ev))
    one = c("proposal_create", **call)
    two = c("proposal_create", **call)  # the answer was lost; the host sends it again with the version it knew
    assert two["repeated"] and two["proposal_id"] == one["proposal_id"] and two["task_version"] == one["task_version"]
    assert hw["inst"].sql("SELECT count(*) FROM tfai_proposal WHERE economic_event_id = %s", [ev[0]]) == [(1,)]
    assert c.no("proposal_create", **{**call, **proposal(ev, "Another text")}) == ("E-INPUT-KEY", "KEY_USED")
    assert c.no("proposal_create", **{**call, "idempotency_key": "x"}) == ("E-INPUT-KEY", "IDEMPOTENCY_KEY")
    v = dict(task_id=t["task_id"], task_version=one["task_version"])
    r = c.raw("proposal_create", **v, **proposal(hw["events"][6]))  # a new record without a key
    assert (r["code"], r["field"]) == ("E-INPUT-KEY", "idempotency_key")
    assert c.no("proposal_create", task_id=t["task_id"], idempotency_key="no-version-1", **proposal(hw["events"][6])) == ("E-TASK-CONTEXT-REQUIRED", "TASK_VERSION")
    c("task_cancel", **v)


@pytest.mark.req("AI-021")
def test_a_record_of_a_running_task_is_written_only_through_it(hw):
    c, g = hw["claude"], hw["gpt"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][6]))
    rec = dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert g.no("proposal_validate", **rec) == ("E-TASK-CONTEXT-REQUIRED", "TASK")
    for same in (p["proposal_id"].upper(), p["proposal_id"].replace("-", ""), "{%s}" % p["proposal_id"]):  # another way to write the same id
        assert g.no("proposal_validate", **{**rec, "proposal_id": same}) == ("E-TASK-CONTEXT-REQUIRED", "TASK"), same
    u = running(hw, host="gpt")
    assert g.no("proposal_validate", task_id=u["task_id"], task_version=u["task_version"], idempotency_key="other-task-1", **rec) == ("E-TASK-CONTEXT-REQUIRED", "OTHER_TASK")
    # the user's own page needs no task: the user confirms what a running task has read
    _, reading = bill(hw)
    d = running(hw, skill="DOCUMENT_INTAKE_V1", purpose="Read a bill")
    e = c.write(d, "extraction_submit", **reading)
    done = web(hw, "extraction_confirm", record_id=e["record_id"], decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"} for v in e["values"] if v["present"]])
    assert done["ok"] and c("task_get", task_id=d["task_id"])["records"][0]["state"] == "CONFIRMED"
    web(hw, "task_cancel", task_id=d["task_id"])
    # waiting for the user: nothing is written, by anyone else, until the answer
    now = c("task_get", task_id=t["task_id"])
    q = c("task_checkpoint", task_id=t["task_id"], task_version=now["task_version"], checkpoint=NOTES, state="WAITING_OPERATOR", question="Which account holds the deposit?")
    assert q["state"] == "WAITING_OPERATOR"
    assert c.no("proposal_create", task_id=t["task_id"], task_version=q["task_version"], idempotency_key="waiting-0001", **proposal(hw["events"][7]))[0] == "E-TASK-WAITING"
    home = c("worklist")
    assert [x["question"] for x in home["work_tasks"] if x["task_id"] == t["task_id"]] == ["Which account holds the deposit?"] and home["instructions_version"] >= 0
    assert web(hw, "task_restart", task_id=t["task_id"])["code"].startswith("E-INPUT")  # the answer is missing
    r = web(hw, "task_restart", task_id=t["task_id"], answer="The savings account")
    assert r["state"] == "OPEN" and r["checkpoint"]["answers"] == [{"question": "Which account holds the deposit?", "answer": "The savings account"}] and r["budget"]["retries_used"] == 0
    for x in (r, u):
        web(hw, "task_cancel", task_id=x["task_id"])


@pytest.mark.req("AI-021")
def test_a_reading_of_an_ended_task_needs_its_version_however_its_id_is_written(hw):
    c, g = hw["claude"], hw["gpt"]
    t = running(hw, skill="DOCUMENT_INTAKE_V1", purpose="Read a bill and stop")
    _, reading = bill(hw)
    r = c.write(t, "extraction_submit", **reading)
    end = c("task_cancel", task_id=t["task_id"], task_version=t["task_version"])
    was = end["records"][0]["object_version"]
    for rid in (r["record_id"], r["record_id"].upper()):
        assert g.no("extraction_verify", record_id=rid, values=[]) == ("E-VER-STALE", "OBJECT_VERSION")
        assert g.no("extraction_verify", record_id=rid, values=[], object_version=was - 1) == ("E-VER-STALE", "OBJECT_VERSION")


@pytest.mark.req("AI-022")
def test_a_rejected_record_does_not_hold_up_the_end_of_a_task(hw):
    c, g = hw["claude"], hw["gpt"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][11]))
    for step in ("proposal_validate", "proposal_submit"):
        p = c.write(t, step, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    s = g("task_switch_provider", task_id=t["task_id"], task_version=t["task_version"], host_label="ChatGPT")
    assert s["records"][0]["needs_check"]
    w = web(hw, "proposal_decide", proposal_id=p["proposal_id"], lock_version=s["records"][0]["object_version"], version_no=p["version_no"], content_sha256=p["content_sha256"], decision="REJECT")
    assert w["ok"], w
    now = g("task_get", task_id=t["task_id"])
    assert [(x["state"], x["needs_check"]) for x in now["records"]] == [("REJECTED", False)]
    d = g("task_checkpoint", task_id=t["task_id"], task_version=now["task_version"], checkpoint=NOTES, state="DONE", outcome="Nothing to record", output=output(hw, now))
    assert d["state"] == "DONE"


@pytest.mark.req("AI-023")
@pytest.mark.req("AI-014")
def test_a_changed_source_or_rule_stops_the_task(hw):
    c, bk = hw["claude"], hw["A"]
    src, reading = bill(hw, name="june-bill.pdf")
    t = running(hw, skill="DOCUMENT_INTAKE_V1", purpose="Read a bill", source_ids=[src])
    r = c.write(t, "extraction_submit", **reading)
    got = c("task_get", task_id=t["task_id"])["records"]
    assert [(x["object_type"], x["object_id"], x["state"], x["open"]) for x in got] == [("EXTRACTION_RECORD", r["record_id"], "UNCONFIRMED", True)]
    sid, more = bill(hw, name="june-bill.pdf")  # the same file with other bytes
    assert c.no("extraction_submit", task_id=t["task_id"], task_version=t["task_version"], idempotency_key="src-changed-1", **more) == ("E-TASK-STALE", "SOURCE_CHANGED")
    k = c("task_checkpoint", task_id=t["task_id"], task_version=t["task_version"], checkpoint=NOTES)
    assert k["pin_changed"] == "SOURCE_CHANGED"
    assert c.no("task_checkpoint", task_id=t["task_id"], task_version=k["task_version"], checkpoint=NOTES, checked_records=[r["record_id"]]) == ("E-DEP-STALE", "RECORD_NOT_USABLE")
    assert c.raw("task_restart", task_id=t["task_id"], task_version=k["task_version"])["code"] == "E-TASK-SOURCE"
    n = c("task_restart", task_id=t["task_id"], task_version=k["task_version"], source_ids=[sid])
    assert [s["source_id"] for s in n["sources"]] == [sid]
    u = new(hw)
    bk.i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules={"tolerances": {"CAD": "2.50"}, "materiality": "100.00", "ledger_accounts": {bk.acct: "1000"}, "fx_rates": []}, reason="Synthetic rules")
    assert c.no("task_run_start", task_id=u["task_id"], task_version=u["task_version"], host_label="Claude") == ("E-TASK-STALE", "RULES_CHANGED")
    for x in (n, u):
        web(hw, "task_cancel", task_id=x["task_id"])


@pytest.mark.req("AI-024")
def test_the_limits_of_a_task_hold_across_hosts_and_attempts(hw):
    c, g, i = hw["claude"], hw["gpt"], hw["inst"]
    t = running(hw)
    i.sql("UPDATE tfai_work_task SET calls_used = calls_max - 1 WHERE id = %s", [t["task_id"]])
    c.write(t, "proposal_create", **proposal(hw["events"][7]))
    s = g("task_switch_provider", task_id=t["task_id"], task_version=t["task_version"], host_label="ChatGPT")
    assert g.no("proposal_create", task_id=s["task_id"], task_version=s["task_version"], idempotency_key="over-limit-1", **proposal(hw["events"][8])) == ("E-BUDGET", "CALLS")
    i.sql("UPDATE tfai_work_task SET retries_used = retries_max WHERE id = %s", [t["task_id"]])
    assert g.no("task_restart", task_id=s["task_id"], task_version=s["task_version"]) == ("E-BUDGET", "RETRIES")
    assert g.no("task_checkpoint", task_id=s["task_id"], task_version=s["task_version"], checkpoint={"done": []})[0] == "E-CHECKPOINT-FIELD"
    assert g.no("task_checkpoint", task_id=s["task_id"], task_version=s["task_version"], checkpoint={**NOTES, "extra": []})[0] == "E-CHECKPOINT-FIELD"
    g("task_cancel", task_id=s["task_id"], task_version=s["task_version"])


@pytest.mark.req("AI-030")
@pytest.mark.req("AI-031")
def test_a_step_outside_the_system_is_done_once_and_an_unknown_end_blocks(hw):
    c, g = hw["claude"], hw["gpt"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][9]))
    v = dict(task_id=t["task_id"], task_version=t["task_version"])
    op = dict(key="mail-draft-0001", what="Make a draft mail to the CPA", record_id=p["proposal_id"])
    assert c("task_operation", **v, **op)["proceed"] is True
    assert c("task_operation", **v, **op)["proceed"] is False  # a second time: look, do not do it
    assert c("task_operation", task_id=t["task_id"], key=op["key"], state="UNKNOWN", result="No answer from the mail service")["operation"]["state"] == "UNKNOWN"
    lock = dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert c.no("proposal_validate", **v, idempotency_key="blocked-0001", **lock) == ("E-OPERATION-UNKNOWN", "RECORD")
    assert c.no("proposal_validate", **v, idempotency_key="blocked-0002", **{**lock, "proposal_id": p["proposal_id"].upper()}) == ("E-OPERATION-UNKNOWN", "RECORD")
    assert web(hw, "proposal_decide", **lock, decision="APPROVE")["code"] == "E-OPERATION-UNKNOWN"  # from anyone
    assert c.no("task_operation", **v, key="mail-second-001", what="Tell the CPA", depends_on=[op["key"]]) == ("E-OPERATION-UNKNOWN", "DEPENDS_ON")
    assert c.no("task_checkpoint", **v, checkpoint=NOTES, state="DONE", outcome="x", output={})[0] == "E-OPERATION-UNKNOWN"
    assert c.raw("task_operation", task_id=t["task_id"], key=op["key"], state="DONE")["code"].startswith("E-INPUT")  # says what was looked at
    s = g("task_switch_provider", **v, host_label="ChatGPT")
    assert [(o["key"], o["state"]) for o in s["operations"]] == [(op["key"], "UNKNOWN")] and s["unknown_operations"] == 1
    d = web(hw, "task_operation", task_id=t["task_id"], key=op["key"], state="DONE", evidence="The draft is in the mailbox")
    assert d["operation"]["state"] == "DONE"
    v["task_version"] = s["task_version"]
    n = dict(key="mail-second-001", what="Tell the CPA", depends_on=[op["key"]])
    assert g("task_operation", **v, **n)["proceed"]
    g("task_operation", task_id=t["task_id"], key=n["key"], state="FAILED", result="Refused")
    again = g("task_operation", **v, **n)
    assert again["proceed"] and again["operation"]["attempts"] == 2
    g("task_operation", task_id=t["task_id"], key=n["key"], state="DONE")
    assert g.no("task_operation", task_id=t["task_id"], key=n["key"], state="FAILED")[0] == "E-OPERATION-STATE"
    web(hw, "task_cancel", task_id=t["task_id"])


@pytest.mark.req("CORE-001")
def test_a_task_belongs_to_one_company(hw):
    a, b = hw["claude"], Host(hw, "Claude", "B")
    assert web(hw, "skill_release_activate", "B")["ok"]
    t = running(hw)
    for tool, more in (("task_get", {}), ("task_cancel", {"task_version": t["task_version"]}), ("task_restart", {"task_version": t["task_version"]}),
                       ("task_run_start", {"task_version": t["task_version"], "host_label": "Claude"}), ("task_checkpoint", {"task_version": t["task_version"], "checkpoint": NOTES}),
                       ("task_operation", {"task_version": t["task_version"], "key": "other-company-1", "what": "x"})):
        assert b.no(tool, task_id=t["task_id"], **more)[0] == "E-NOT-FOUND", tool
    r = b.raw("proposal_create", task_id=t["task_id"], task_version=t["task_version"], idempotency_key="other-company-2", **proposal(hw["events"][10]))
    assert (r["code"], r["reason"]) == ("E-TASK-STALE", "NO_SUCH_TASK") and "task_id" not in r
    assert b("task_list")["work_tasks"] == [] and t["task_id"] in {x["task_id"] for x in a("task_list")["work_tasks"]}
    src, _ = bill(hw)
    assert b.no("task_create", purpose="x", skill_key="RECONCILE_MONTH_V1", source_ids=[src])[0] == "E-TASK-SOURCE"
    a("task_cancel", task_id=t["task_id"], task_version=t["task_version"])


# ---------------------------------------------------------------- instructions (AI-033, FU-12)
@pytest.mark.req("AI-033")
def test_the_instructions_have_versions_and_a_running_task_keeps_its_own(hw):
    c, b = hw["claude"], Host(hw, "Claude", "B")
    one = c("requirement_add", words="bank first", understanding="Work the bank account before the cards.", effect="AT_ONCE")
    t = running(hw)
    v1 = c("instructions_get")
    assert "Work the bank account before the cards." in {x["text"] for x in v1["lines"]} and v1["version"] == v1["current_version"]
    assert "Work the bank account before the cards." not in {x["text"] for x in b("instructions_get")["lines"]}
    allc = c("requirement_add", words="short", understanding="Answer in three lines.", effect="AT_ONCE", for_all_companies=True)
    v2 = c("instructions_get")
    # a line for all companies counts in every company of the person who gave it, and in no company of another person
    second = hw["inst"].ok(hw["A"].owner, "company_create", legal_name="CO-HA Second Synthetic")["company_id"]
    assert v2["version"] > v1["version"] and "Answer in three lines." in {x["text"] for x in c("instructions_get", company_id=second)["lines"]}
    assert "Answer in three lines." not in {x["text"] for x in b("instructions_get")["lines"]}
    assert c("instructions_get", version=v1["version"])["lines"] == v1["lines"]  # every earlier version can be read
    got = c("task_get", task_id=t["task_id"])
    assert got["pins"]["instructions_version"] == v1["version"] and got["instructions_current_version"] == v2["version"]
    assert "Answer in three lines." not in {x["text"] for x in got["instructions"]}
    c("requirement_change", requirement_no=one["requirement_no"], change="WITHDRAW", note="no longer")
    c("requirement_change", requirement_no=allc["requirement_no"], change="WITHDRAW", note="no longer")
    after = {x["text"] for x in c("instructions_get")["lines"]}
    assert not after & {"Work the bank account before the cards.", "Answer in three lines."}
    c("task_cancel", task_id=t["task_id"], task_version=t["task_version"])


@pytest.mark.req("AI-033")
def test_a_shared_line_holds_no_data_of_a_company_and_no_line_a_credential(hw):
    c = hw["claude"]
    for text in ("The rent is 1,250.00 a month", "Ask books@example.test", "The account is 004512345", "Only for CO-HA Synthetic", "Take CAD 45 off"):
        assert c.no("requirement_add", words="x", understanding=text, effect="AT_ONCE", for_all_companies=True)[0] == "E-INSTRUCTIONS-COMPANY-DATA", text
    r = c("requirement_add", words="x", understanding="Only for CO-HB Synthetic", effect="AT_ONCE", for_all_companies=True)  # a company of somebody else: a refusal would tell that it exists
    c("requirement_change", requirement_no=r["requirement_no"], change="WITHDRAW", note="done")
    r = c("requirement_add", words="x", understanding="The rent is 1,250.00 a month", effect="AT_ONCE")  # its own company: allowed
    c("requirement_change", requirement_no=r["requirement_no"], change="WITHDRAW", note="done")
    for scope in ({}, {"for_all_companies": True}):
        assert c.no("requirement_add", words="x", understanding="password: hunter2hunter2", effect="AT_ONCE", **scope)[0] == "E-INPUT-CREDENTIAL"


# ---------------------------------------------------------------- the contract of the tools (NFR-019, FU-22)
@pytest.mark.req("NFR-019")
def test_every_tool_has_one_schema_and_the_digest_covers_it(hw):
    i = hw["inst"]
    schemas = {n: s for n, s in i.sql("SELECT name, tfai_tool_schema(name) FROM tfai_tool")}
    for n, s in schemas.items():
        assert s["type"] == "object" and all(p.get("type") for p in s["properties"].values()), n
    w = schemas["proposal_create"]["properties"]
    assert {"task_id", "task_version", "idempotency_key"} <= set(w) and "idempotency_key" not in schemas["proposal_get"]["properties"]
    v = schemas["vehicle_set"]["properties"]
    assert [v[k]["type"] for k in ("ontario_90", "opening_km", "names", "accounts")] == ["boolean", "object", "array", "object"] and schemas["vehicle_rate_set"]["properties"]["year"]["type"] == "integer"
    was = i.sql("SELECT tfai_contract_digest()")[0][0]
    keep = i.sql("SELECT types FROM tfai_tool WHERE name = 'task_checkpoint'")[0][0]
    i.sql("UPDATE tfai_tool SET types = types - 'output' WHERE name = 'task_checkpoint'")
    assert i.sql("SELECT tfai_contract_digest()")[0][0] != was
    i.sql("UPDATE tfai_tool SET types = %s::jsonb WHERE name = 'task_checkpoint'", [json.dumps(keep)])
    assert i.sql("SELECT tfai_contract_digest()")[0][0] == was


@pytest.mark.parametrize("schema, value, bad", [
    ({"type": "object", "required": ["a"], "additionalProperties": False, "properties": {"a": {"type": "string", "pattern": "^x+$"}}}, {"a": "xx"}, None),
    ({"type": "object", "required": ["a"], "properties": {"a": {"type": "string"}}}, {}, "a"),
    ({"type": "object", "additionalProperties": False, "properties": {"a": {"type": "string"}}}, {"b": 1}, "b"),
    ({"type": "array", "items": {"type": "integer"}, "maxItems": 2}, [1, 2.5], "[1]"),
    ({"type": "array", "items": {"type": "integer"}, "maxItems": 1}, [1, 2], "items"),
    ({"type": "string", "enum": ["A", "B"]}, "C", "enum"),
    ({"type": "string"}, None, "type"),
])
def test_a_value_is_checked_against_a_schema(hw, schema, value, bad):
    got = hw["inst"].sql("SELECT tfai_schema_check(%s::jsonb, %s::jsonb)", [json.dumps(schema), json.dumps(value)])[0][0]
    assert (got is None) if bad is None else (got and bad in got), got


def test_the_migration_is_reversible_and_history_stops_it(hw, tmp_path_factory, bootstrapped):
    with pytest.raises(AssertionError, match="E-(HANDOFF|TRADE)-HISTORY"):
        hw["inst"].manage("migrate", "--database", "operator", "banking", "0043_cpa_package")
    inst = world(tmp_path_factory, "handrev")
    text = "SELECT md5(string_agg(name || description, '|' ORDER BY name)) FROM tfai_tool"
    now, functions, said = _head(inst), _functions(inst), inst.sql(text)
    inst.manage("migrate", "--database", "operator", "banking", "0043_cpa_package")
    assert _head(inst) == 57
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now == 82 and _functions(inst) == functions and inst.sql(text) == said
