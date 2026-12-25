"""WP-07, the rest of the acceptance criteria of the handover: a task that goes from one host to the other and back keeps an approval, its pins
and every field; a late result; a changed package; the end on a replaced source; both hosts read a document through tools only; one statement
in three formats; separate connections (AI-001, AI-010, AI-012, AI-013, AI-022, AI-023, AI-026, AI-029, AI-032, NFR-018, SKL-005, SKL-008;
AT-062). Synthetic data only."""
import uuid

import pytest

from .conftest import super_sql  # noqa: F401  (the cluster of the module)
from .test_wp05_chain import EXPECTED, MARCH, READING, csv_import, new_account, pdf_reading, table
from .test_wp07_handoff import NOTES, Host, bill, expire, hw, new, proposal, running, web  # noqa: F401  (hw is the fixture)

KEPT = ("purpose", "skill", "checkpoint", "sources", "pins", "operations", "open_exceptions", "company", "period", "budget", "instructions")


def rejected(w):
    return w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'TASK_STALE_REJECTED'")[0][0]


def key():
    return uuid.uuid4().hex


@pytest.mark.req("AI-010")
@pytest.mark.req("AI-012")
@pytest.mark.req("AI-013")
def test_there_and_back_again_nothing_is_lost(hw):  # noqa: F811
    c, g, i = hw["claude"], hw["gpt"], hw["inst"]
    src, _ = bill(hw)
    t = running(hw, host="gpt", purpose="Propose the entry of the chair", source_ids=[src])
    p = g.write(t, "proposal_create", **proposal(hw["events"][0]))
    r = g.write(t, "proposal_validate", proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    r = g.write(t, "proposal_submit", proposal_id=p["proposal_id"], lock_version=r["lock_version"])
    done = web(hw, "proposal_decide", proposal_id=p["proposal_id"], lock_version=r["lock_version"], version_no=r["version_no"], content_sha256=r["content_sha256"],
               decision="APPROVE")
    assert done["ok"], done
    v = dict(task_id=t["task_id"], task_version=t["task_version"])
    e = g("exception_raise", **v, idempotency_key=key(), code="REVIEW_REQUIRED", subject_type="SOURCE", subject_id=src, risk="LOW", note="Synthetic question")
    v["task_version"] = e["task_version"]
    g("task_operation", **v, key="draft-mail-0001", what="Make a draft mail to the CPA")
    notes = {**NOTES, "assumptions": ["The chair is for the office", "The bill is in CAD"], "open_issues": ["Which account?"]}
    k = g("task_checkpoint", **v, checkpoint=notes)
    before = g("task_get", task_id=t["task_id"])
    assert [(s["source_id"], len(s["sha256"]), s["current"]) for s in before["sources"]] == [(src, 64, True)]
    assert before["records"][0]["state"] == "APPROVED_PENDING_POSTING" and before["checkpoint"] == notes and "REVIEW_REQUIRED" in {x["code"] for x in before["open_exceptions"]} and len(before["operations"]) == 1
    version = k["task_version"]
    for host in (c, g):
        s = host("task_switch_provider", task_id=t["task_id"], task_version=version, host_label=host.name)
        version = s["task_version"]
        now = host("task_get", task_id=t["task_id"])
        assert {f: now[f] for f in KEPT} == {f: before[f] for f in KEPT}
        assert now["checkpoint_no"] == len(now["history"]) and now["history"][-1]["event"] == "SWITCHED"  # a switch is a line of the history
        assert now["records"][0]["state"] == "APPROVED_PENDING_POSTING"
        # the step outside the system is not done a second time by the next host
        assert host("task_operation", task_id=t["task_id"], task_version=version, key="draft-mail-0001", what="Make a draft mail to the CPA")["proceed"] is False
        n = rejected(hw)
        other = g if host is c else c
        assert other.no("proposal_create", task_id=t["task_id"], task_version=version - 1, idempotency_key=key(), **proposal(hw["events"][1])) == ("E-TASK-STALE", "VERSION")
        assert rejected(hw) == n + 1 and host("task_get", task_id=t["task_id"])["checkpoint"] == notes
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [p["proposal_id"]]) == [("APPROVED_PENDING_POSTING",)]
    web(hw, "task_operation", task_id=t["task_id"], key="draft-mail-0001", state="DONE", evidence="Seen in the mailbox")
    web(hw, "task_cancel", task_id=t["task_id"])


@pytest.mark.req("AI-022")
def test_a_result_that_comes_after_the_switch_changes_nothing(hw):  # noqa: F811
    c, g = hw["claude"], hw["gpt"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][2]))
    s = g("task_switch_provider", task_id=t["task_id"], task_version=t["task_version"], host_label="ChatGPT")
    now = s["records"][0]["object_version"]
    assert now == p["lock_version"] + 1
    n, rec = rejected(hw), dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert c.no("proposal_validate", task_id=t["task_id"], task_version=t["task_version"], idempotency_key=key(), **rec) == ("E-TASK-STALE", "VERSION")
    assert c.no("proposal_validate", **rec) == ("E-TASK-CONTEXT-REQUIRED", "TASK")
    assert rejected(hw) == n + 2
    v = dict(task_id=t["task_id"], task_version=s["task_version"])
    v["task_version"] = g("task_checkpoint", **v, checkpoint=NOTES, checked_records=[p["proposal_id"]])["task_version"]
    assert g.no("proposal_validate", **v, idempotency_key=key(), **rec)[0] == "E-VER-STALE"  # the right task, the old version of the record
    assert g("proposal_validate", **v, idempotency_key=key(), proposal_id=p["proposal_id"], lock_version=now)["status"] == "VALIDATED"
    web(hw, "task_cancel", task_id=t["task_id"])


@pytest.mark.req("AI-023")
def test_what_an_older_package_made_is_checked_again(hw):  # noqa: F811
    c = hw["claude"]
    t = running(hw)
    p = c.write(t, "proposal_create", **proposal(hw["events"][3]))
    first = c("task_get", task_id=t["task_id"])
    assert not first["records"][0]["needs_check"] and {"rules", "instructions_version"} <= set(first["pins"])
    d = c("skill_draft", template_key="RECONCILE_MONTH_V1", budget={"calls": 60})["skill_version_id"]
    assert c("skill_test", skill_version_id=d)["passed"]
    assert web(hw, "skill_activate", skill_version_id=d, delta_sha256=c("skill_delta", skill_version_id=d)["delta_sha256"])["ok"]
    now = c("task_get", task_id=t["task_id"])
    assert now["records"][0]["needs_check"] and now["skill"] == first["skill"]
    assert c.no("proposal_validate", task_id=t["task_id"], task_version=t["task_version"], idempotency_key=key(), proposal_id=p["proposal_id"], lock_version=p["lock_version"])[0] in ("E-DEP-STALE", "E-TASK-STALE")
    r = web(hw, "task_restart", task_id=t["task_id"])
    s = c.start(r)  # the task goes on with the package it began with
    assert s["skill"] == first["skill"] and s["records"][0]["needs_check"]
    lock = s["records"][0]["object_version"]
    v = dict(task_id=t["task_id"], task_version=s["task_version"])
    assert c.no("proposal_validate", **v, idempotency_key=key(), proposal_id=p["proposal_id"], lock_version=lock) == ("E-DEP-STALE", "CHECK_NEEDED")
    k = c("task_checkpoint", **v, checkpoint=NOTES, checked_records=[p["proposal_id"]])
    assert c("proposal_validate", task_id=t["task_id"], task_version=k["task_version"], idempotency_key=key(), proposal_id=p["proposal_id"], lock_version=lock)["status"] == "VALIDATED"
    web(hw, "task_cancel", task_id=t["task_id"])


@pytest.mark.req("AI-029")
def test_a_task_does_not_end_on_a_replaced_source(hw):  # noqa: F811
    c, g = hw["claude"], hw["gpt"]
    src, _ = bill(hw, name="july-bill.pdf")
    t = running(hw, skill="DOCUMENT_INTAKE_V1", purpose="Yearly intake", source_ids=[src])
    s = g("task_switch_provider", task_id=t["task_id"], task_version=t["task_version"], host_label="ChatGPT")
    bill(hw, name="july-bill.pdf")  # the same file with other bytes
    v = dict(task_id=t["task_id"], task_version=s["task_version"])
    out = {"documents": [], "not_read": [], "problems": []}
    assert g.no("task_checkpoint", **v, checkpoint=NOTES, state="DONE", outcome="Read", output=out) == ("E-TASK-STALE", "SOURCE_CHANGED")
    expire(hw, t)
    assert g("task_get", task_id=t["task_id"])["state"] in ("RUNNING", "TIMED_OUT")
    web(hw, "task_cancel", task_id=t["task_id"])
    _, more = bill(hw)
    assert g.raw("extraction_submit", **v, idempotency_key=key(), **more)["code"] == "E-TASK-STALE"


@pytest.mark.req("AI-001")
@pytest.mark.req("SKL-005")
def test_each_host_reads_a_document_through_tools_only(hw):  # noqa: F811
    other = Host(hw, "Claude", "B")
    for name in ("claude", "gpt"):
        h = hw[name]
        src, reading = bill(hw, supplier=f"Synthetic {name}")
        t = running(hw, host=name, skill="DOCUMENT_INTAKE_V1", purpose="Read a bill", source_ids=[src])
        e = h.write(t, "extraction_submit", **reading)
        got = Host(hw, "A new session")("extraction_get", source_id=src)["records"][0]  # nothing but the database
        assert [v["value"] for v in got["values"]] == [v["value"] for v in e["values"]]
        assert other.no("extraction_get", source_id=src)[0] == "E-NOT-FOUND"
        # the text of a document or a host cannot take the place of the user
        r = h.raw("extraction_confirm", task_id=t["task_id"], task_version=t["task_version"], idempotency_key=key(), record_id=e["record_id"],
                  decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"} for v in e["values"] if v["present"]])
        assert r["ok"] is False and hw["inst"].sql("SELECT count(*) FROM tfai_extracted_value WHERE record_id = %s AND state = 'CONFIRMED'", [e["record_id"]]) == [(0,)], r
        d = h("task_get", task_id=t["task_id"])
        assert d["skill"]["key"] == "DOCUMENT_INTAKE_V1" and d["skill"]["skill_version_id"] and d["budget"]["cost"] == "not reported"
        web(hw, "task_cancel", task_id=t["task_id"])


@pytest.mark.req("SKL-008")
def test_one_statement_in_three_formats_gives_one_result(hw):  # noqa: F811
    c, bk, i = hw["claude"], hw["A"], hw["inst"]
    acct = [new_account(bk, n, institution=f"Synthetic {n}") for n in ("7101", "7202", "7303")]
    t = running(hw, skill="STATEMENT_INTAKE_V1", purpose="Read the statement of March")
    src, res = csv_import(bk, acct[0], "2026-03-01", "2026-03-31", MARCH, "1000.00", "1150.00")
    made = [(src, None, res["statement_id"])]
    for last4, label in (("7202", "text-pdf"), ("7303", "scanned-pdf")):
        sid, rec = pdf_reading(bk, READING, last4=last4, label=label)
        s = c.write(t, "statement_import", record_id=rec["record_id"])
        made.append((sid, rec["record_id"], s["statement_id"]))
    assert [table(i, m[2]) for m in made] == [EXPECTED] * 3
    out = {"statements": [{"source_id": a, "statement_id": x, "outcome": "IMPORTED", **({"record_id": b} if b else {})} for a, b, x in made], "not_read": [], "problems": []}
    v = dict(task_id=t["task_id"], task_version=t["task_version"], checkpoint=NOTES, state="DONE", outcome="Three statements")
    bad = {**out, "statements": [{**out["statements"][0], "outcome": "GUESSED"}]}
    assert c.no("task_checkpoint", **v, output=bad)[0] == "E-SKILL-OUTPUT"
    assert c("task_checkpoint", **v, output=out)["state"] == "DONE"


@pytest.mark.req("AI-026")
@pytest.mark.req("AI-032")
@pytest.mark.req("NFR-018")
def test_each_host_has_a_connection_of_its_own(hw):  # noqa: F811
    i = hw["inst"]
    c, g = Host(hw, "Claude"), Host(hw, "ChatGPT")
    mine = {hw["A"].cid}
    for h in (c, g):
        assert {x["company_id"] for x in h("company_list")["companies"]} == mine
        assert h.no("worklist", company_id=hw["B"].cid)[0] == "E-NOT-FOUND"  # beyond the grant of the user
    t = c.start(c("task_create", purpose="x", skill_key="RECONCILE_MONTH_V1"))
    # the name a host gives itself opens nothing
    s = g("task_switch_provider", task_id=t["task_id"], task_version=t["task_version"], host_label="Claude")
    assert g.no("task_get", task_id=t["task_id"], company_id=hw["B"].cid)[0] == "E-NOT-FOUND"
    i.sql("UPDATE tfai_connection SET revoked_at = now() WHERE id = %s", [g.cred["connection_id"]])
    late = g.raw("task_get", task_id=t["task_id"])
    assert late["ok"] is False, late
    assert g.raw("task_cancel", task_id=t["task_id"], task_version=s["task_version"])["ok"] is False
    assert c("task_get", task_id=t["task_id"])["state"] == "RUNNING"
    assert "provider" not in {n for n, in i.sql("SELECT name FROM tfai_tool")} and i.sql("SELECT count(*) FROM tfai_tool WHERE name LIKE 'provider_%%'") == [(0,)]
    assert c.raw("provider_policy_set")["code"] == "E-UNKNOWN-TOOL"
    c("task_cancel", task_id=t["task_id"], task_version=s["task_version"])
