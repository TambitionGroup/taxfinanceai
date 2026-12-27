"""Payroll by fiscal year, K3 (Owner, 2026-12-24: every report made at one click goes by the fiscal year; FU-41 to FU-46; schema head 61).
A synthetic company with the fiscal year June to May: the register, the remittances, the folder of the pay files and the page go by the
fiscal year that holds the pay date; year-to-date amounts, rates, opening figures and T4 drafts stay by calendar year, as the CRA wants
them. Isolated synthetic instance; synthetic people, hours and amounts only."""
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .h2 import fid
from .test_b05_banking import BANK_MAP
from .test_wp02_intake import T0, company
from .test_wp12_desk import _functions, _head, make, year
from .test_wp14_payroll import OPENING, OWNER, approve, bank, clock, do, home, host, no, one, status

STAFF = {**OWNER, "frequency": "MONTHLY", "rate": "4000.00", "relation": "NONE", "ei": "INSURABLE", "ei_reason": "", "vacation_method": "EACH_PERIOD"}
# a period belongs to the year of its pay date: April is paid on May 7 (fiscal 2026), May on June 4 (fiscal 2027)
DEC = dict(frequency="MONTHLY", start_date="2026-12-01", end_date="2026-12-31", pay_date="2026-12-31")
JAN = dict(frequency="MONTHLY", start_date="2027-01-01", end_date="2027-01-31", pay_date="2027-01-31")
APR = dict(frequency="MONTHLY", start_date="2027-04-01", end_date="2027-04-30", pay_date="2027-05-07")
MAY = dict(frequency="MONTHLY", start_date="2027-05-01", end_date="2027-05-31", pay_date="2027-06-04")


def pay(w, co, p):
    """Open the period, enter eight hours for every working day, calculate and approve."""
    r = do(w, co, "payroll_period_open", **p)
    a, b = (date.fromisoformat(p[k]) for k in ("start_date", "end_date"))
    every = [a + timedelta(days=i) for i in range((b - a).days + 1)]
    rows = [{"date": d.isoformat(), **({"regular": "8.00"} if d.weekday() < 5 else {})} for d in every]
    for t in one(w, co, r["period_id"])["timesheets"]:
        do(w, co, "timesheet_record", timesheet_id=t["timesheet_id"], rows=rows, reason="Read from the signed paper")
    do(w, co, "payroll_calculate", period_id=r["period_id"])
    approve(w, co, r["period_id"])
    return r["period_id"]


@pytest.fixture(scope="module")
def fy(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("payroll-fiscal"), "payfy")
    clock(w, T0)
    for n in ("A", "B"):
        co = w["cos"][n] = company(w["inst"], n)
        co["home"] = fid(f"home{n}")
        home(w, co)
    a = w["cos"]["A"]
    w["inst"].settle(a["owner"], "profile_set", company_id=a["cid"], fiscal_year_end="05-31", fiscal_period_start="2026-06-01", functional_currency="CAD")
    clock(w, datetime(2027, 6, 10, 15, 0, tzinfo=timezone.utc))
    do(w, a, "employee_set", **{**STAFF, "name": "Synthetic One", "effective_from": "2026-12-01"})
    do(w, a, "employee_set", **{**STAFF, "name": "Synthetic Two", "start_date": "2026-12-01", "effective_from": "2026-12-01"})
    do(w, a, "employee_set", **{**STAFF, "name": "Synthetic Three", "start_date": "2027-04-01", "effective_from": "2027-04-01"})
    do(w, a, "payroll_opening_set", employee_code="E001", **{**OPENING, "until": "2026-11-30"})
    for pack in ("T4127-123", "T4127-124"):
        do(w, a, "payroll_rates_confirm", pack=pack)
    do(w, a, "payroll_settings_set", remitter="QUARTERLY", effective_from="2027-04-01")
    # before a later fiscal year is written: an accepted settings version withdraws open years it does not list
    a["acct"] = w["inst"].settle(a["owner"], "account_register", company_id=a["cid"], kind="BANK", currency="CAD", institution="Synthetic Bank", display_name="Chequing", identifier="4321")["account_id"]
    a["map"] = w["inst"].ok(a["owner"], "mapping_create", company_id=a["cid"], kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    a["p"] = {k: pay(w, a, p) for k, p in (("DEC", DEC), ("JAN", JAN), ("APR", APR), ("MAY", MAY))}
    yield w


def spec(w, co, kind, fiscal_year, **p):
    r = w["inst"].ok(co["owner"], "output_request", company_id=co["cid"], report=kind, fiscal_year=fiscal_year, **p)
    return w["inst"].sql("SELECT spec FROM tfai_output WHERE id = %s", [r["output_id"]])[0][0], r


@pytest.mark.req("PAY-008")
@pytest.mark.req("PAY-006")
def test_the_pay_files_lie_in_the_folder_of_the_fiscal_year_that_holds_the_pay_date(fy):
    a = fy["cos"]["A"]
    got = fy["inst"].sql("SELECT report, fiscal_year, count(*), min(folder) FROM tfai_output WHERE company_id = %s AND report IN ('TIMESHEET', 'PAYSLIP', 'PAY_PERIOD_SUMMARY') "
                         "GROUP BY 1, 2", [a["cid"]])
    assert sorted(got) == [(r, y, n, f"Inbox/{y}/26-Timesheet-Payroll/Pay-Slips" if r == "PAYSLIP" else f"50-Corp-Reports/{y}/Payroll") for r, y, n in (
        ("PAYSLIP", 2026, 7), ("PAYSLIP", 2027, 3), ("PAY_PERIOD_SUMMARY", 2026, 3), ("PAY_PERIOD_SUMMARY", 2027, 1), ("TIMESHEET", 2026, 7), ("TIMESHEET", 2027, 3))]


@pytest.mark.req("PAY-008")
def test_the_register_holds_the_pay_dates_of_the_fiscal_year_and_each_once(fy):
    a = fy["cos"]["A"]
    year(fy, a, 2027)  # the next fiscal year is recorded
    s26, r = spec(fy, a, "PAYROLL_REGISTER", 2026)
    s27, _ = spec(fy, a, "PAYROLL_REGISTER", 2027)
    assert "Fiscal year 2026-06-01 to 2027-05-31, by pay date" in s26["lines"] and r["fiscal_year"] == 2026
    assert [x[0] for x in s26["sheets"][0]["rows"]] == ["2026-12-31"] * 2 + ["2027-01-31"] * 2 + ["2027-05-07"] * 3
    assert [x[0] for x in s27["sheets"][0]["rows"]] == ["2027-06-04"] * 3
    # by employee: two calendar years in one sum; opening figures from before June 1 are named and not added
    gross = {x[0]: x[3] for x in s26["sheets"][1]["rows"]}
    slips = [ln for k in ("DEC", "JAN", "APR") for ln in one(fy, a, a["p"][k])["lines"]]
    assert gross == {c: sum(int(D(ln["figures"]["gross"]) * 100) for ln in slips if ln["employee_code"] == c) for c in ("E001", "E002", "E003")}
    assert [n for n in s26["notes"] if n.startswith("Opening figures")] == ["Opening figures for pay dates in and outside this fiscal year are not in here: E001 from 2026-01-01 to 2026-11-30."]
    assert not [n for n in s27["notes"] if n.startswith("Opening figures")]


@pytest.mark.req("PAY-008")
@pytest.mark.req("PAY-015")
def test_a_remitting_period_stands_once_in_the_fiscal_year_in_which_it_ends(fy):
    a = fy["cos"]["A"]
    s26, s27 = (spec(fy, a, "PAYROLL_REMITTANCES", y)[0] for y in (2026, 2027))
    assert [(x[0], x[1], x[5]) for x in s26["sheets"][0]["rows"]][6:] == [("2026-12-01", "2026-12-31", 2), ("2027-01-01", "2027-01-31", 2), ("2027-02-01", "2027-02-28", 0), ("2027-03-01", "2027-03-31", 0)]
    assert [x[0] for x in s26["sheets"][0]["rows"]][:6] == [f"2026-{m:02}-01" for m in range(6, 12)]  # June to November: pay from before this system
    assert any(n.startswith("The opening figures of the year are not divided") for n in s26["notes"]) and not any(n.startswith("The opening figures") for n in s27["notes"])
    assert [(x[0], x[1], x[5]) for x in s27["sheets"][0]["rows"]] == [("2027-04-01", "2027-06-30", 6)]
    assert "The period 2027-04-01 to 2027-06-30 ends after this fiscal year and is not in here." in s26["notes"]
    assert "The period 2027-04-01 to 2027-06-30 also holds pay dates of the fiscal year before." in s27["notes"]
    assert [n for n in s27["notes"] if "ends after this fiscal year" in n] == ["The period 2028-04-01 to 2028-06-30 ends after this fiscal year and is not in here."]


@pytest.mark.req("PAY-008")
@pytest.mark.req("PAY-009")
def test_the_page_shows_one_fiscal_year_the_present_one_first(fy):
    a = fy["cos"]["A"]
    now, before = status(fy, a), status(fy, a, year=2026)
    assert (now["year"], [x["pay_date"] for x in now["periods"]], [x["period_from"] for x in now["remittances"]]) == (2027, ["2027-06-04"], ["2027-04-01"])
    assert now["fiscal_years"] == [{"start_date": "2027-06-01", "end_date": "2028-05-31", "recorded": True}]
    assert [x["pay_date"] for x in before["periods"]] == ["2027-05-07", "2027-01-31", "2026-12-31"]
    assert [x["period_from"] for x in before["remittances"]] == [f"2026-{m:02}-01" for m in range(6, 13)] + ["2027-01-01", "2027-02-01", "2027-03-01"]
    assert next(e for e in before["employees"] if e["code"] == "E001")["opening"]["until"] == "2026-11-30"
    assert status(fy, a, period_id=a["p"]["APR"])["year"] == 2026 and status(fy, a, period_id=a["p"]["MAY"])["year"] == 2027
    # a year that is not recorded yet follows from the year end on Settings; what waits does not depend on the year shown
    later = status(fy, a, year=2028)
    assert later["fiscal_years"] == [{"start_date": "2028-06-01", "end_date": "2029-05-31", "recorded": False}] and later["periods"] == [] and later["open"] == now["open"]
    assert no(fy, a, "payroll_status", year="x")["code"] == "E-OUTPUT-YEAR"


@pytest.mark.req("PAY-004")
def test_the_t4_drafts_and_the_year_to_date_stay_by_calendar_year(fy):
    a, inst = fy["cos"]["A"], fy["inst"]
    # December stands in fiscal 2027 like January, but the CPP and EI of January start again from nothing
    rows = inst.sql("SELECT y.code, y.n, (y.lines ->> 'gross')::bigint, (y.opening IS NOT NULL) FROM tfai_payroll_year(%s, 2026, false) y", [a["cid"]])
    assert [(c, n, o) for c, n, _, o in rows] == [("E001", 1, True), ("E002", 1, False)]
    assert [(c, n) for c, n in inst.sql("SELECT code, n FROM tfai_payroll_year(%s, 2027, false)", [a["cid"]])] == [("E001", 3), ("E002", 3), ("E003", 2)]
    t4, r = spec(fy, a, "T4_DRAFTS", 2026)
    assert "Calendar year 2026" in t4["lines"] and r["fiscal_year"] == 2026


@pytest.mark.req("PAY-003")
def test_the_first_pay_of_january_asks_for_no_opening_figures(fy):
    """UL-049: paid once a month on the last day, the pay before that of January 31 was in the year before. Red: E-PAYROLL-OPENING for 2027."""
    a, inst = fy["cos"]["A"], fy["inst"]
    assert inst.sql("SELECT count(*) FROM tfai_pay_opening WHERE company_id = %s AND year = 2027", [a["cid"]]) == [(0,)]
    assert {ln["employee_code"] for ln in one(fy, a, a["p"]["JAN"])["lines"]} == {"E001", "E002"}


@pytest.mark.req("PAY-008")
def test_one_bank_line_proves_one_pay_also_at_the_edge_of_a_year(fy):
    a, inst = fy["cos"]["A"], fy["inst"]
    line = bank(fy, a, "2026-12-15", "2027-01-14", "5000.00", [("2027-01-02", "Wages", "-1234.56")])["Wages"]
    with psycopg.connect(inst.super_url()) as c:  # rolled back: the same net pay on December 31 and January 5
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_pay_period SET end_date = '2027-01-05', pay_date = '2027-01-05' WHERE id = %s", [a["p"]["JAN"]])
        n = c.execute("""UPDATE tfai_pay_line SET state = 'FINAL', final_at = now(), returned = '{}', result = result || '{"net": 123456}' WHERE state = 'FINAL' AND period_id IN (%s, %s) AND employee_id = """
                      "(SELECT id FROM tfai_employee WHERE company_id = %s AND code = 'E001')", [a["p"]["DEC"], a["p"]["JAN"], a["cid"]]).rowcount
        got = [c.execute("SELECT t.pay_date::text, b.bank_line::text FROM tfai_payroll_bank(%s, %s, %s) b JOIN tfai_pay_line l ON l.id = b.pay_line "
                         "JOIN tfai_pay_period t ON t.id = l.period_id", [a["cid"], *days]).fetchall()
               for days in (("2026-06-01", "2027-05-31"), ("2026-06-01", "2026-12-31"), ("2027-01-01", "2027-05-31"))]
        c.rollback()
    # in one year, and the same when the year would end between the two: the later pay does not take the line again
    assert n == 2 and got == [[("2026-12-31", line)], [("2026-12-31", line)], []]


@pytest.mark.req("PAY-008")
def test_two_fiscal_years_that_begin_in_one_calendar_year_are_told_apart_by_their_last_day(fy):
    a, inst = fy["cos"]["A"], fy["inst"]
    with psycopg.connect(inst.super_url()) as c:  # June 2026 to May 2027 becomes January to May 2027
        c.execute("SET LOCAL session_replication_role = replica")
        assert c.execute("UPDATE tfai_fiscal_period SET start_date = '2027-01-01' WHERE company_id = %s AND start_date = '2026-06-01'", [a["cid"]]).rowcount == 1, inst.sql("SELECT start_date, end_date, status FROM tfai_fiscal_period WHERE company_id = %s", [a["cid"]])
    try:
        st = status(fy, a, year=2027)
        assert [x["end_date"] for x in st["fiscal_years"]] == ["2027-05-31", "2028-05-31"] and [x["pay_date"] for x in st["periods"]] == ["2027-06-04", "2027-05-07", "2027-01-31"]
        assert host(fy, a, "output_request", report="PAYROLL_REGISTER", fiscal_year=2027)["code"] == "E-OUTPUT-YEAR"
        assert [x[0] for x in spec(fy, a, "PAYROLL_REGISTER", 2027, period_end="2028-05-31")[0]["sheets"][0]["rows"]] == ["2027-06-04"] * 3
        assert [x[0] for x in spec(fy, a, "PAYROLL_REMITTANCES", 2027, period_end="2028-05-31")[0]["sheets"][0]["rows"]] == ["2027-04-01"]
    finally:
        with psycopg.connect(inst.super_url()) as c:
            c.execute("SET LOCAL session_replication_role = replica")
            c.execute("UPDATE tfai_fiscal_period SET start_date = '2026-06-01' WHERE company_id = %s AND start_date = '2027-01-01'", [a["cid"]])


@pytest.mark.req("PAY-009")
def test_without_a_fiscal_year_no_pay_period_is_opened_and_the_page_says_so(fy):
    b, inst = fy["cos"]["B"], fy["inst"]
    do(fy, b, "employee_set", **{**STAFF, "name": "Synthetic Other", "effective_from": "2026-12-01"})
    r = no(fy, b, "payroll_period_open", **MAY)
    assert (r["code"], r["field"]) == ("E-OUTPUT-YEAR", "pay_date")
    assert inst.sql("SELECT count(*) FROM tfai_pay_period WHERE company_id = %s", [b["cid"]]) == [(0,)]
    st = status(fy, b)
    assert (st["year"], st["fiscal_years"], st["periods"], st["remittances"]) == (2027, [], [], [])
    # a pay date before the first fiscal year of the company
    a = fy["cos"]["A"]
    assert no(fy, a, "payroll_period_open", frequency="MONTHLY", start_date="2026-04-01", end_date="2026-04-30", pay_date="2026-04-30")["code"] in ("E-OUTPUT-YEAR", "E-PAYROLL-PERIOD")


@pytest.mark.req("REL-005")
def test_the_migration_goes_back_and_forward(fy):
    inst, a = fy["inst"], fy["cos"]["A"]
    here = _functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")
    inst.manage("migrate", "--database", "operator", "banking", "0046_rerun_match")
    assert _head(inst) == 60 and inst.sql("SELECT basis FROM tfai_output_kinds() WHERE report LIKE 'PAYROLL_%%' ORDER BY no", []) == [("CALENDAR",)] * 2
    assert len(inst.sql("SELECT * FROM tfai_payroll_bank(%s, 2027)", [a["cid"]])) == 0
    inst.manage("migrate", "--database", "operator", "banking")
    inst.accept_inbox()
    assert _head(inst) == 74 and (_functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")) == here
