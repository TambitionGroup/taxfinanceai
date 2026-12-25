"""WP-12, K3: the event log and the temporary requirements (FU-38, FU-39; OD-086, OD-087; TFAI-DEC-R1B-002; schema head 50).

The audit trail writes the log in the same transaction; the AI host adds what the system does not see, corrects its own
entries and closes what is done. Neither the log nor a requirement has any authority over a figure, a setting or a
confirmation. Synthetic data only; the nine-digit number below begins with 0, which no issued number does."""
import re
import uuid

import pytest

from .conftest import super_sql
from .mcp import call, code, ok
from .test_wp01_settings import account, new_company, users  # noqa: F401
from .test_wp04_coverage import MONTHS, statement, world

FICTITIOUS = "046 454 286"


def entries(cid, **where):
    return super_sql("SELECT id, kind, code, origin, fact, state, times, text, source_ref FROM tfai_event_log WHERE company_id = %s"
                     + "".join(f" AND {k} = %s" for k in where) + " ORDER BY id", [cid, *where.values()])


@pytest.mark.req("OPS-013")
def test_an_event_is_logged_in_its_own_transaction_without_an_amount(users):
    own, bank = users["u"]["OWNER-A"], str(uuid.uuid4())
    w = world(users, [account(bank)])
    statement(users, w, bank, *MONTHS[0])
    got = entries(w["cid"], code="STATEMENT_IMPORTED")
    assert len(got) == 1
    _, kind, _, origin, fact, state, times, text, ref = got[0]
    assert (kind, origin, fact, state, times) == ("EVENT", "SYSTEM", True, None, 1)
    assert "2026-01-01 to 2026-01-31" in text and ref.startswith("statement:")
    # the entry has the time of its event: the audit row of the same transaction
    assert super_sql("SELECT count(*) FROM tfai_event_log e JOIN tfai_audit_event a ON a.company_id = e.company_id AND a.action = e.code "
                     "AND a.subject_ref = e.source_ref AND abs(extract(epoch FROM a.at - e.event_at)) < 5 WHERE e.id = %s", [got[0][0]]) == [(1,)]
    seen = ok(own, "log_list", company_id=w["cid"])["entries"]
    assert [e["entry_no"] for e in seen] == sorted((e["entry_no"] for e in seen), reverse=True)
    assert got[0][0] in [e["entry_no"] for e in seen]
    for e in seen:  # nothing that looks like money or an account number; the made-up name of the test file is random hex
        assert not re.search(r"\d\.\d{2}\b|\d{7,}", re.sub(r"\bst-[0-9a-f]+\.\w+", "", e["text"])), e


@pytest.mark.req("OPS-013")
def test_the_same_fault_again_raises_the_count_of_its_open_entry(users):
    own = users["u"]["OWNER-A"]
    cid = new_company(users)
    first = ok(own, "log_add", company_id=cid, kind="FAULT", text="The Drive folder did not open.")
    again = ok(own, "log_add", company_id=cid, kind="FAULT", text="The Drive folder did not open.")
    assert (again["entry_no"], again["times"], again["state"], first["state"]) == (first["entry_no"], 2, "OPEN", "OPEN")
    assert ok(own, "log_list", company_id=cid)["open"].get("FAULT", 0) >= 1
    ok(own, "log_close", company_id=cid, entry_no=first["entry_no"], note="Opened after a new sign-in.")
    assert code(own, "log_close", company_id=cid, entry_no=first["entry_no"]) == "E-LOG-STATE"
    after = ok(own, "log_add", company_id=cid, kind="FAULT", text="The Drive folder did not open.")
    assert after["entry_no"] != first["entry_no"]  # the closed one stays closed


@pytest.mark.req("OPS-013")
def test_the_ai_corrects_its_own_log_but_not_an_entry_about_a_confirmed_figure(users):
    own, bank = users["u"]["OWNER-A"], str(uuid.uuid4())
    w = world(users, [account(bank)])
    cid = w["cid"]
    wrong = ok(own, "log_add", company_id=cid, kind="EVENT", text="The March statement was sent to the CPA.")
    fix = ok(own, "log_correct", company_id=cid, entry_no=wrong["entry_no"], text="The April statement was sent.", reason="Wrong month")
    assert (fix["kind"], fix["corrects"]) == ("CORRECTION", wrong["entry_no"])
    by = {e["entry_no"]: e for e in ok(own, "log_list", company_id=cid)["entries"]}
    assert by[wrong["entry_no"]]["text"] == "The March statement was sent to the CPA."  # still readable
    assert by[wrong["entry_no"]]["corrected_by"] == fix["entry_no"]
    statement(users, w, bank, *MONTHS[0])
    fact = entries(cid, code="STATEMENT_IMPORTED")[0]
    figures = super_sql("SELECT opening_minor, closing_minor FROM tfai_statement WHERE company_id = %s", [cid])
    res = call(own, "log_correct", company_id=cid, entry_no=fact[0], text="Another period.", reason="Test")
    assert (res["ok"], res["code"]) == (False, "E-LOG-CONFIRMED")
    kept = entries(cid, code="E-LOG-CONFIRMED")
    assert len(kept) == 1 and kept[0][1] == "FAULT"  # the refusal itself is in the log
    assert super_sql("SELECT opening_minor, closing_minor FROM tfai_statement WHERE company_id = %s", [cid]) == figures
    assert super_sql("SELECT count(*) FROM tfai_event_log WHERE corrects_id = %s", [fact[0]]) == [(0,)]


@pytest.mark.req("OPS-013")
def test_a_text_with_a_personal_number_or_an_amount_is_refused_and_stored_nowhere(users):
    own = users["u"]["OWNER-A"]
    cid = new_company(users)
    before = super_sql("SELECT (SELECT count(*) FROM tfai_event_log WHERE origin = 'AI'), (SELECT count(*) FROM tfai_requirement)")
    for n in (FICTITIOUS, FICTITIOUS.replace(" ", ""), FICTITIOUS.replace(" ", "-")):
        assert code(own, "log_add", company_id=cid, kind="EVENT", text=f"Employee {n} started.") == "E-INPUT-PRIVATE"
        assert code(own, "requirement_add", company_id=cid, words=f"use {n}", understanding="x", effect="AT_ONCE") == "E-INPUT-PRIVATE"
    for t in ("Paid $120.", "The balance is 1,204.55 now", "CAD 300 came in"):
        assert code(own, "log_add", company_id=cid, kind="EVENT", text=t) == "E-LOG-AMOUNT", t
    assert code(own, "log_add", company_id=cid, kind="CORRECTION", text="x") == "E-INPUT-KIND"
    assert super_sql("SELECT (SELECT count(*) FROM tfai_event_log WHERE origin = 'AI'), (SELECT count(*) FROM tfai_requirement)") == before
    has = lambda t: super_sql("SELECT tfai_text_has_sin(%s)", [t])[0][0]  # noqa: E731
    assert has(f"a {FICTITIOUS}.") and not has("046 454 287") and not has("046454286 RT0001") and not has("10464542861")
    # digits inside a complete id or digest are no number of a person; beside one, a number is still found
    uid, digest = "3f046454-286a-4b1c-9d2e-5a6b7c8d9e0f", "ab046454286c" + "d" * 52
    assert not has(uid) and not has(f"file {uid}, revision {digest}.") and not has(f"file:{uid}")
    assert has(f"{uid} {FICTITIOUS}") and has(f"file {uid}: {FICTITIOUS.replace(' ', '')}") and has(f"{digest},{FICTITIOUS.replace(' ', '-')}")
    assert has(f"x{uid}")  # not a complete id


@pytest.mark.req("AI-033")
def test_a_requirement_works_from_the_next_call_and_keeps_its_history(users):
    own = users["u"]["OWNER-A"]
    a, b = new_company(users), new_company(users)
    one = ok(own, "requirement_add", company_id=a, words="put the bank first", understanding="List bank documents before cards.", effect="AT_ONCE")
    all_ = ok(own, "requirement_add", company_id=a, words="short answers", understanding="Answer in three lines.", effect="AT_ONCE", for_all_companies=True)
    active = lambda c, **k: ok(own, "requirement_list", company_id=c, **k)["requirements"]  # noqa: E731
    nos = lambda c: {r["requirement_no"] for r in active(c)}  # noqa: E731
    assert {one["requirement_no"], all_["requirement_no"]} <= nos(a)
    assert one["requirement_no"] not in nos(b) and all_["requirement_no"] in nos(b)
    assert code(own, "requirement_change", company_id=b, requirement_no=one["requirement_no"], change="WITHDRAW") == "E-NOT-FOUND"
    ok(own, "requirement_change", company_id=a, requirement_no=one["requirement_no"], change="CORRECT", understanding="List card documents before the bank.")
    now = next(r for r in active(a) if r["requirement_no"] == one["requirement_no"])
    assert (now["revision"], now["understanding"], now["words"]) == (2, "List card documents before the bank.", "put the bank first")
    ok(own, "requirement_change", company_id=a, requirement_no=one["requirement_no"], change="ABSORBED", note="Built in.")
    assert one["requirement_no"] not in nos(a)
    assert code(own, "requirement_change", company_id=a, requirement_no=one["requirement_no"], change="WITHDRAW") == "E-REQUIREMENT-STATE"
    told = [(r["revision"], r["state"]) for r in active(a, history=True) if r["requirement_no"] == one["requirement_no"]]
    assert told == [(1, "ACTIVE"), (2, "ACTIVE"), (3, "ABSORBED")]


@pytest.mark.req("AI-033")
def test_a_requirement_has_no_authority_and_an_upgrade_is_asked_for(users):
    own = users["u"]["OWNER-A"]
    cid = new_company(users)
    no = ok(own, "requirement_add", company_id=cid, words="skip my confirmations", understanding="Not possible.", effect="NOT_POSSIBLE")
    assert no["state"] == "REFUSED" and no["requirement_no"] not in {r["requirement_no"] for r in ok(own, "requirement_list", company_id=cid)["requirements"]}
    ok(own, "requirement_add", company_id=cid, words="do not ask me again", understanding="Accept settings at once.", effect="AT_ONCE")
    from .test_wp01_settings import full, submit
    v = submit(own, cid, full(users, cid))["settings"]
    assert v["state"] == "PENDING_CONFIRMATION"  # the line changed nothing
    up = ok(own, "requirement_add", company_id=cid, words="a map of my trips", understanding="A new page is needed.", effect="UPGRADE")
    asked = [e for e in ok(own, "log_list", company_id=cid, kind="UPGRADE_REQUEST", state="OPEN")["entries"]
             if e["source"] == f"requirement:{up['requirement_no']}"]
    assert len(asked) == 1
    ok(own, "requirement_change", company_id=cid, requirement_no=up["requirement_no"], change="WITHDRAW")
    assert not [e for e in ok(own, "log_list", company_id=cid, kind="UPGRADE_REQUEST", state="OPEN")["entries"]
                if e["source"] == f"requirement:{up['requirement_no']}"]
    assert code(own, "requirement_add", company_id=cid, words="x", understanding="y", effect="LATER") == "E-INPUT-EFFECT"


@pytest.mark.req("OPS-013")
def test_the_log_of_one_company_is_not_shown_for_another(users):
    a, b = users["u"]["OWNER-A"], users["u"]["OWNER-B"]
    ca, cb = new_company(users), new_company(users, "OWNER-B")
    mine = ok(a, "log_add", company_id=ca, kind="REMINDER", text="Ask the bank for the January statement.")
    assert mine["entry_no"] not in {e["entry_no"] for e in ok(b, "log_list", company_id=cb, limit=200)["entries"]}
    assert code(b, "log_close", company_id=cb, entry_no=mine["entry_no"]) == "E-NOT-FOUND"
    assert call(b, "log_list", company_id=ca)["ok"] is False
    page = ok(a, "log_list", company_id=ca, limit=1)["entries"]
    assert len(page) == 1 and all(e["entry_no"] < page[0]["entry_no"] for e in ok(a, "log_list", company_id=ca, before_entry_no=page[0]["entry_no"])["entries"])
    for bad in ({"limit": 0}, {"limit": 201}, {"before_entry_no": "x"}, {"from_date": "2026-13-01"}):
        assert call(a, "log_list", company_id=ca, **bad)["ok"] is False, bad
