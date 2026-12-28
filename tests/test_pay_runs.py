# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 4 (TFAI-DEC-NEXT-003; TFAI-NVR-002 R-051, R-082, R-083, R-131, R-134, R-173, R-174; schema head 71): timesheets of every
form, the approval of a pay run, the pay slips in the Inbox, the payment notice and the question about wages paid outside the system.
The company has the fiscal year June 2025 to May 2026, called 2025. The tests of this file follow one another through that winter.
Isolated synthetic instance; synthetic people, hours and amounts only."""
import json
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .h2 import MY_DRIVE, fid
from .test_wp02_intake import PDF, ag, bind, company, current_chains, ok, request_root
from .test_wp12_desk import _functions, _head, make, year
from .test_wp14_payroll import CIPHER, OWNER, approval, approve, clock, codes, do, drop, filled, host, line, no, one, pay_slips, read, sheet, status, write_all

STAFF = {**OWNER, "frequency": "SEMI_MONTHLY", "relation": "NONE", "ei": "INSURABLE", "ei_reason": "", "vacation_method": "EACH_PERIOD", "effective_from": "2026-01-01"}
PEOPLE = {"E001": "Synthetic One", "E002": "Synthetic Two", "E003": "Synthetic Three"}
JAN1 = dict(frequency="SEMI_MONTHLY", start_date="2026-01-01", end_date="2026-01-15", pay_date="2026-01-15")
JAN2 = dict(frequency="SEMI_MONTHLY", start_date="2026-01-16", end_date="2026-01-31", pay_date="2026-01-31")
FEB1 = dict(frequency="SEMI_MONTHLY", start_date="2026-02-01", end_date="2026-02-15", pay_date="2026-02-15")
FEB2 = dict(frequency="SEMI_MONTHLY", start_date="2026-02-16", end_date="2026-02-28", pay_date="2026-02-28")
FOLDER = "2025/26-Timesheet-Payroll"
SLIPS = "Inbox/2025/26-Timesheet-Payroll/Pay-Slips"


def work(a, b, hours="8"):
    """The working days from a to b with their hours, as an AI or a person writes them from a paper."""
    d, e = date.fromisoformat(a), date.fromisoformat(b)
    return [{"date": x.isoformat(), "regular": hours} for x in (d + timedelta(days=i) for i in range((e - d).days + 1)) if x.weekday() < 5]


@pytest.fixture(scope="module")
def w(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("pay-runs"), "payrun")
    clock(w, datetime(2026, 1, 20, 15, 0, tzinfo=timezone.utc))
    co = w["cos"]["A"] = company(w["inst"], "A")
    co["home"] = fid("homeA")
    bind(w, co)
    for role in ("INBOX", "PROCESSED"):
        rid, folder, _ = request_root(w, co, role)
        chain = [co["home"], w["main"], MY_DRIVE]
        found = {"mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false", "parent_count": "1", "chain": chain}
        res = ok(ag(w, "agent_roots", {"report": {"company_id": co["cid"], "request_id": rid, "folder": found, "current_chains": current_chains(w["inst"])}}, when=w["now"]))
        co["roots"][role] = {"folder_id": folder, "chain": chain, "version": res["root_version"]}
    year(w, co, 2025)
    for name in PEOPLE.values():
        do(w, co, "employee_set", **{**STAFF, "name": name})
    for e in status(w, co)["employees"]:
        do(w, co, "employee_sin_set", employee_id=e["employee_id"], **CIPHER)
    do(w, co, "payroll_rates_confirm", pack="T4127-122")
    co["jan1"] = do(w, co, "payroll_period_open", **JAN1)["period_id"]
    w["co"] = co
    return w


@pytest.fixture(autouse=True)
def desk_clock(w, monkeypatch):
    """The desk helpers of WP-12 sign with the clock of this instance."""
    from . import test_wp12_desk as desk
    monkeypatch.setattr(desk, "call", lambda w, method, body: ag(w, method, body, when=w["now"]))


def paper(w, name, code="E001", **p):
    """The AI assistant reads one paper of the timesheet folder."""
    src = drop(w, w["co"], f"%PDF-1.4 {name}".encode(), f"{name}.pdf", FOLDER, PDF)[0]
    r = host(w, w["co"], "timesheet_submit", employee_code=code, source_id=src, **{"approval": "APPROVED", "approved_by": "Synthetic Manager", **p})
    assert r["ok"], r
    return r


def decide(w, r, decision="CONFIRM", **p):
    return do(w, w["co"], "timesheet_decide", paper_id=r["paper"]["paper_id"], content_sha256=r["paper"]["content_sha256"], decision=decision, **p)


def orders(w, report):
    return w["inst"].sql("SELECT variant, version_no, state, folder, year_name, spec, files FROM tfai_output WHERE company_id = %s AND report = %s ORDER BY variant, version_no", [w["co"]["cid"], report])


def t4_open(w):
    r = w["inst"].ok(w["co"]["owner"], "output_request", company_id=w["co"]["cid"], report="T4_DRAFTS", fiscal_year=2026)
    spec = w["inst"].sql("SELECT spec FROM tfai_output WHERE id = %s", [r["output_id"]])[0][0]
    return [" ".join(str(c) for c in x) for x in spec["sheets"][0]["rows"]]


# ---------------------------------------------------------------- 1. the payroll year is opened
@pytest.mark.req("PAY-010")
def test_the_first_period_of_a_year_asks_for_wages_paid_outside_the_system(w):  # 18.4
    ask = [m for m in status(w, w["co"])["open"] if m["code"].startswith("OUTSIDE_WAGES")]
    assert ask == [{"code": "OUTSIDE_WAGES", "pay_year": 2026, "employees": list(PEOPLE)}], ask
    assert host(w, w["co"], "wage_outside_set", year=2026, answer="NONE")["code"] == "E-CONFIRM-PERSON"


@pytest.mark.req("PAY-012")
def test_the_system_makes_one_timesheet_for_each_person_and_an_empty_form(w):  # 10.9
    got = orders(w, "TIMESHEET")
    assert [(v, n) for v, n, *_ in got] == [(f"{c} 2026-01-01 to 2026-01-15", 1) for c in PEOPLE]
    for (_, _, _, folder, _, spec, _), (code, name) in zip(got, PEOPLE.items()):
        s = spec["sheets"][0]
        assert [c["title"] for c in s["columns"]] == ["Date", "Day", "Regular", "Overtime", "Public holiday", "Vacation", "Unpaid"]
        assert [r[0] for r in s["rows"]] == [f"2026-01-{d:02d}" for d in range(1, 16)]
        text = " ".join(spec["lines"])
        assert code in text and name in text and "2026-01-01 to 2026-01-15" in text and "2026" not in folder
    (empty,) = orders(w, "TIMESHEET_EMPTY")
    assert "Employee: ____" in " ".join(empty[5]["lines"]) and all(x is None for r in empty[5]["sheets"][0]["rows"] for x in r)


# ---------------------------------------------------------------- 2. the papers of a timesheet
@pytest.mark.req("PAY-004")
def test_the_same_week_on_three_kinds_of_paper_is_one_week(w):  # 10.1
    week = dict(days=work("2026-01-05", "2026-01-09"), printed_total="40")
    got = [paper(w, n, medium=n, **week) for n in ("weekly list", "own weekly form", "payroll slip")]
    assert [r["state"] for r in got] == ["WAITING", "DUPLICATE", "DUPLICATE"]
    first = got[0]["paper"]
    for r in got:
        assert [r["paper"][k] for k in ("employee_code", "name", "days", "days_total")] == ["E001", "Synthetic One", first["days"], "40"]
    assert [r["paper"].get("same_as_id") for r in got[1:]] == [first["paper_id"]] * 2
    r = decide(w, got[0])
    assert r["state"] == "CONFIRMED" and [(x["start_date"], x["state"]) for x in r["periods"]] == [("2026-01-01", "DAYS_MISSING")]
    assert "2026-01-05" not in r["periods"][0]["missing"] and "2026-01-12" in r["periods"][0]["missing"]
    assert no(w, w["co"], "timesheet_decide", paper_id=got[1]["paper"]["paper_id"], content_sha256=first["content_sha256"], decision="CONFIRM")["code"] in ("E-VALUE-CHANGED", "E-STATE-TRANSITION")


@pytest.mark.req("PAY-004")
def test_a_total_that_does_not_fit_or_a_missing_approval_waits_for_a_person(w):  # 10.2, 10.5
    co = w["co"]
    r = paper(w, "total", "E002", days=work("2026-01-05", "2026-01-09"), printed_total="37.5")
    assert r["state"] == "WAITING" and r["paper"]["findings"][0] == {"code": "TOTAL_DIFFERS", "days_total": "40", "printed_total": "37.5"}
    assert {"code": "TIMESHEET_PAPER", "employees": ["E002"], "papers": 1} in status(w, co)["open"]
    ref = dict(paper_id=r["paper"]["paper_id"], content_sha256=r["paper"]["content_sha256"])
    assert host(w, co, "timesheet_decide", decision="CONFIRM", reason="It is right", **ref)["code"] == "E-CONFIRM-PERSON"
    assert no(w, co, "timesheet_decide", decision="CONFIRM", **ref)["field"] == "reason"
    assert no(w, co, "timesheet_decide", decision="CONFIRM", reason="x", **{**ref, "content_sha256": "0" * 64})["code"] == "E-VALUE-CHANGED"
    r = paper(w, "not approved", "E003", days=work("2026-01-05", "2026-01-09"), approval="NOT_APPROVED")
    assert r["state"] == "WAITING" and [f["code"] for f in r["paper"]["findings"]] == ["NOT_APPROVED"]
    # neither of them reached the period
    assert [t["state"] for t in one(w, co, co["jan1"])["timesheets"]] == ["WAITING"] * 3
    for x in status(w, co)["papers"]:
        if x["state"] == "WAITING":
            decide(w, {"paper": x}, "REFUSE", reason="The person writes a new one")
    assert "TIMESHEET_PAPER" not in codes(w, co)
    # hours that cannot be: refused with the day
    bad = no(w, co, "timesheet_submit", employee_code="E003", approval="APPROVED", days=[{"date": "2026-01-05", "regular": "20", "overtime": "5"}])
    assert (bad["code"], bad["field"], bad["row"], bad["rule"]) == ("E-INPUT", "days", 1, "MORE_THAN_24")


@pytest.mark.req("PAY-012")
def test_a_completed_form_is_read_without_an_ai_and_counts_once(w):  # 10.10
    co = w["co"]
    hours = {x["date"]: {"Regular": "8.00"} for x in work("2026-01-01", "2026-01-15")}
    for code in PEOPLE:
        data = filled(sheet(w, co, code, "2026-01-01"), hours)
        read(w, co, data, f"{code} form.csv", FOLDER)
        read(w, co, data + b"\r\n", f"{code} form again.csv", FOLDER)
    got = one(w, co, co["jan1"])["timesheets"]
    assert [(t["state"], t["basis"], t["hours"]) for t in got] == [("ACCEPTED", "FILE", "88")] * 3
    n = w["inst"].sql("SELECT count(*) FROM tfai_timesheet_reading WHERE company_id = %s AND state = 'ACCEPTED'", [co["cid"]])[0][0]
    assert n == 3


# ---------------------------------------------------------------- 3. the pay run
@pytest.mark.req("PAY-005")
@pytest.mark.req("PAY-006")
def test_an_approved_pay_run_gives_the_pay_slips_and_the_payment_notice(w):  # 10.11, 18.1
    co = w["co"]
    assert no(w, co, "payroll_approve", period_id=co["jan1"], content_sha256="0" * 64)["rule"] == "CALCULATE"
    do(w, co, "payroll_calculate", period_id=co["jan1"])
    assert one(w, co, co["jan1"])["approval"]["state"] == "READY" and pay_slips(write_all(w)) == {}
    assert host(w, co, "payroll_approve", **approval(w, co, co["jan1"]))["code"] == "E-CONFIRM-PERSON"
    assert no(w, co, "payroll_approve", period_id=co["jan1"], content_sha256="0" * 64)["code"] == "E-VALUE-CHANGED"
    r = approve(w, co, co["jan1"])
    assert r["pay_slips"] == 3 and do(w, co, "payroll_approve", **approval(w, co, co["jan1"]))["state"] == "UNCHANGED"
    # the notice: the net pay of each person on the pay date, the amount for the CRA on its due date
    p = one(w, co, co["jan1"])
    figures = {x["employee_code"]: x["figures"] for x in p["lines"]}
    notice = p["notice"]
    assert [(x["employee_code"], x["name"], x["net"]) for x in notice["employees"]] == [(c, n, figures[c]["net"]) for c, n in PEOPLE.items()]
    assert D(notice["net_total"]) == sum(D(f["net"]) for f in figures.values()) and notice["pay_date"] == "2026-01-15"
    want = sum(D(f[k]) for f in figures.values() for k in ("cpp", "cpp2", "ei", "tax", "employer_cpp", "employer_cpp2", "employer_ei"))
    assert (D(notice["cra"]["amount"]), notice["cra"]["due"]) == (want, "2026-02-16")  # the 15th is a Sunday
    done = write_all(w)
    slips = pay_slips(done)
    assert len(slips) == 3 and all(o["formats"] == ["PDF"] and o["path"] == SLIPS for o in slips.values()), {n: o["path"] for n, o in done.items()}
    assert all("*** *** 286" in o["spec"] and "{{SIN" not in o["spec"] for o in slips.values())
    note = next(json.loads(o["spec"]) for n, o in done.items() if n.startswith("Payment notice"))
    assert "This notice starts no payment." in note["notes"][0] and [r[3] for r in note["sheets"][0]["rows"]] == ["2026-01-15"] * 3 and note["sheets"][1]["rows"][0][3] == "2026-02-16"
    # all of them in one file, and nothing under another year
    (z,) = orders(w, "PAYSLIP_ZIP")
    assert z[2:5] == ("WRITTEN", "50-Corp-Reports/2025/Payroll", "2025") and len(z[5]["members"]) == 3
    files = one(w, co, co["jan1"])["files"]
    assert {m["file_id"] for m in z[5]["members"]} == {f["files"][0]["file_id"] for f in files if f["report"] == "PAYSLIP"}
    assert {x["report"] for x in files} >= {"PAYSLIP", "PAYSLIP_ZIP", "PAYMENT_NOTICE", "TIMESHEET", "TIMESHEET_EMPTY"}
    assert w["inst"].sql("SELECT folder FROM tfai_output WHERE company_id = %s AND report <> 'T4_DRAFTS' AND (folder LIKE '%%2026%%' OR year_name = '2026')", [co["cid"]]) == []


@pytest.mark.req("PAY-010")
def test_a_wage_paid_outside_the_system_is_never_missing_in_the_t4_draft_without_a_notice(w):  # 18.4
    co = w["co"]
    assert sum("Was a wage of the year paid outside this system before 2026-01-15?" in x for x in t4_open(w)) == 3
    # the wage of January 1: the amount is asked for, and the draft says that it is missing
    said = dict(year=2026, answer="SOME", note="Paid by cheque on January 1")
    assert [do(w, co, "wage_outside_set", **said)["state"] for _ in range(2)] == ["SET", "UNCHANGED"]
    assert [c for c in codes(w, co) if c.startswith("OUTSIDE")] == ["OUTSIDE_WAGES_AMOUNT"]
    assert sum("Wages of the year were paid outside this system and are not in this draft" in x for x in t4_open(w)) == 3
    # nothing was paid after all: the question is closed
    do(w, co, "wage_outside_set", year=2026, answer="NONE")
    assert not [c for c in codes(w, co) if c.startswith("OUTSIDE")] and not [x for x in t4_open(w) if "outside this system" in x]


@pytest.mark.req("PAY-013")
def test_a_pay_slip_of_the_system_in_the_inbox_is_neither_read_nor_copied(w):  # 7.22
    co, inst = w["co"], w["inst"]
    slip = next(f for f in one(w, co, co["jan1"])["files"] if f["report"] == "PAYSLIP" and f["employee_code"] == "E001")
    sha = inst.sql("SELECT files -> 0 ->> 'sha256' FROM tfai_output WHERE company_id = %s AND report = 'PAYSLIP' AND name = %s", [co["cid"], slip["name"]])[0][0]
    rid = inst.ok(co["owner"], "intake_request", company_id=co["cid"])["request_id"]
    mine, again, other = slip["files"][0]["file_id"], fid("again"), fid("other")
    folder = SLIPS.removeprefix("Inbox/")
    items = [{"file_id": mine, "revision": "r1", "name": slip["files"][0]["name"], "folder": folder, "sha256": sha}, {"file_id": again, "revision": "r1", "name": "slip.pdf", "folder": FOLDER, "sha256": sha},
             {"file_id": other, "revision": "r1", "name": "letter.pdf", "folder": FOLDER, "sha256": "1" * 64}]
    r = ok(ag(w, "agent_intake_progress", {"company_id": co["cid"], "request_id": rid, "items": items, "run_state": "DONE"}, company=co["cid"], when=w["now"]))
    state = {x["file_id"]: x["state"] for x in r["items"]}
    assert state[mine] == state[again] == "HELD" and state[other] != "HELD"
    got = {x["file_id"]: (x["again"], x["replaced"]) for x in do(w, co, "inbox_list")["system"]}
    assert got == {mine: (False, False), again: (True, False)}
    assert inst.sql("SELECT count(*) FROM tfai_inbox_file WHERE company_id = %s AND file_id = ANY (%s)", [co["cid"], [mine, again]]) == [(0,)]
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s AND blob_sha256 = %s", [co["cid"], sha]) == [(0,)]


@pytest.mark.req("PAY-005")
def test_hours_that_differ_from_the_approved_run_are_named_with_person_and_period_only(w):  # 10.8
    co = w["co"]
    before = line(w, co, co["jan1"], "E002")
    r = paper(w, "later paper", "E002", days=[{"date": "2026-01-08", "regular": "7"}])
    assert {"code": "DAY_DIFFERS", "date": "2026-01-08", "here": "7", "there": "8"} in r["paper"]["findings"]
    r = decide(w, r, reason="Left an hour early")
    assert [x["state"] for x in r["periods"]] == ["FINAL"]
    s = status(w, co, period_id=co["jan1"])
    assert [(d["employee_code"], d["start_date"], d["date"], d["kind"], d["run"], d["sheet"]) for d in s["differences"]] == [("E002", "2026-01-01", "2026-01-08", "regular", "8", "7")]
    assert "HOURS_DIFFER" in codes(w, co) and line(w, co, co["jan1"], "E002") == before  # the check never changes a pay slip


@pytest.mark.req("PAY-013")
def test_a_corrected_run_adds_a_second_version_beside_the_first(w):  # 10.12
    co = w["co"]
    first = {f["employee_code"]: f for f in one(w, co, co["jan1"])["files"] if f["report"] == "PAYSLIP"}
    gross = D(line(w, co, co["jan1"], "E001")["figures"]["gross"])
    do(w, co, "payroll_reopen", period_id=co["jan1"], reason="A bonus was forgotten")
    do(w, co, "payroll_amount_set", period_id=co["jan1"], employee_code="E001", kind="BONUS", amount="100.00", reason="Agreed in December")
    do(w, co, "payroll_calculate", period_id=co["jan1"])
    assert D(line(w, co, co["jan1"], "E001")["figures"]["gross"]) >= gross + 100
    approve(w, co, co["jan1"])
    done = pay_slips(write_all(w))
    assert len(done) == 3 and all(o["archive"] is None and o["path"] == SLIPS for o in done.values())
    mine = [f for f in one(w, co, co["jan1"])["files"] if f["report"] == "PAYSLIP" and f["employee_code"] == "E001"]
    assert [(f["version"], f["replaced"], f["state"], f["folder"]) for f in mine] == [(2, False, "WRITTEN", SLIPS), (1, True, "SUPERSEDED", SLIPS)]
    assert mine[1]["files"] == first["E001"]["files"] and mine[0]["files"][0]["file_id"] != mine[1]["files"][0]["file_id"]
    z = orders(w, "PAYSLIP_ZIP")
    assert [(x[1], x[2]) for x in z] == [(1, "SUPERSEDED"), (2, "WRITTEN")] and mine[0]["files"][0]["file_id"] in {m["file_id"] for m in z[1][5]["members"]}


# ---------------------------------------------------------------- 4. a paper that does not follow the pay periods
@pytest.mark.req("PAY-004")
def test_the_days_of_a_paper_go_to_their_pay_periods_and_a_week_on_two_papers_counts_once(w):  # 10.3, 10.4
    co = w["co"]
    clock(w, datetime(2026, 3, 2, 15, 0, tzinfo=timezone.utc))
    jan = paper(w, "january", from_date="2026-01-16", to_date="2026-01-31", days=work("2026-01-16", "2026-01-31"))
    assert decide(w, jan)["periods"] == []  # no period is open yet: the hours wait for it
    ids = {p["start_date"]: do(w, co, "payroll_period_open", **p)["period_id"] for p in (JAN2, FEB1, FEB2)}
    hours = lambda start: next(t for t in one(w, co, ids[start])["timesheets"] if t["employee_code"] == "E001")  # noqa: E731
    assert (hours("2026-01-16")["state"], hours("2026-01-16")["hours"], hours("2026-02-01")["state"]) == ("ACCEPTED", "88", "WAITING")
    # one form over two months; the last week of January stands on it again
    r = paper(w, "february", from_date="2026-01-26", to_date="2026-02-28", days=work("2026-01-26", "2026-02-28"))
    assert r["state"] == "WAITING" and r["paper"]["findings"] == []
    got = decide(w, r)["periods"]
    assert [(x["start_date"], x["state"]) for x in got] == [("2026-01-16", "ACCEPTED"), ("2026-02-01", "ACCEPTED"), ("2026-02-16", "ACCEPTED")]
    assert [hours(s)["hours"] for s in ids] == ["88", "80", "80"]
    kept = w["inst"].sql("SELECT rows FROM tfai_timesheet_reading g JOIN tfai_timesheet s ON s.id = g.timesheet_id WHERE s.period_id = %s AND g.state = 'ACCEPTED'", [ids["2026-02-01"]])[0][0]
    assert [x["date"] for x in kept if x["regular"] == "8"] == [x["date"] for x in work("2026-02-01", "2026-02-15")]


def test_the_migration_goes_back_and_forward_and_refuses_while_hours_were_confirmed(w):
    inst = w["inst"]
    tools = "SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t"
    here, head = (_functions(inst), inst.sql(tools)), _head(inst)
    r = inst.manage("migrate", "--database", "operator", "banking", "0056_statement_batch", check=False)
    assert r.returncode != 0 and "E-PAY-HISTORY" in r.stdout + r.stderr and _head(inst) == 71
    with psycopg.connect(inst.super_url(), autocommit=True) as c:  # test only: past the immutability triggers
        c.execute("SET session_replication_role = replica")
        for t in ("tfai_timesheet_paper", "tfai_wage_outside"):
            c.execute(f"DELETE FROM {t}")
    inst.manage("migrate", "--database", "operator", "banking", "0056_statement_batch")
    assert _head(inst) == 70 and inst.sql("SELECT count(*) FROM pg_class WHERE relname IN ('tfai_timesheet_paper', 'tfai_wage_outside', 'tfai_cost_item', 'tfai_system_file')") == [(0,)]
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == head and (_functions(inst), inst.sql(tools)) == here
