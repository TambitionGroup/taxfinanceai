# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the two reports of the payroll, "Wages and taxes" and "Benefits and deductions" (banking 0068: report_pay.sql with report_run.sql and
report_act.sql; R-182, R-198, R-270 and R-271; criteria 17.9, 17.10, 17.12, 17.13, 17.15, 17.16 and 17.18): three employees and three pay runs whose sums are
worked out here by hand, one of them worked in December and paid in January; the month of the criterion 17.13; the T4 Summary line by line; the payment notice that
was changed afterwards; wages that were paid before the payroll was kept here; a period without any pay. CPP and EI are worked out from the rates of 2026: 5.95
percent of the pay above 291.66 a month, 1.63 percent, and 1.4 times of it for the employer. The income tax of a pay slip has its own tests against the tables of the
CRA; here round amounts are put in its place before the pay run is approved, so that every sum of a report can be added up by hand. An account of the payroll with
a wrong number is refused by the settings (tests/test_wp01_settings.py). Every name, number and amount is made up."""
import psycopg
import pytest

from .test_bill_papers import firm
from .test_book_reports import (
    END,
    ask,
    check,
    figures,
    order,
    page,
    press,
    rows,
    table,
    titles,
)
from .test_owed_entries import JUNE, drafted
from .test_payroll_fiscal import STAFF
from .test_wp02_intake import at
from .test_wp14_payroll import CIPHER, approve, do, status
from .test_wp15_registers import made

LATE = {"frequency": "MONTHLY", "start_date": "2025-12-01", "end_date": "2025-12-31", "pay_date": "2026-01-05"}  # worked in December, paid in January
JULY = {"frequency": "MONTHLY", "start_date": "2026-07-01", "end_date": "2026-07-31", "pay_date": "2026-07-31"}
AUGUST = {"frequency": "MONTHLY", "start_date": "2026-08-01", "end_date": "2026-08-31", "pay_date": "2026-08-31"}
WHEN = "Wages count on the day they are paid. The report is the same by invoice and by payment."
NOT_IN = "Employer Health Tax and WSIB premiums are not in the total tax liability."


@pytest.fixture(scope="module")
def pay(tmp_path_factory, bootstrapped):
    """The installation of these tests. Its clock stands still on the last day of the year 2026."""
    w = made(tmp_path_factory, "pay", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], END)
    return w


def staffed(pay, name, *people):
    """A company with a payroll: employees with a monthly salary of 4,000.00 from 1 June, unless something else is said, and the rates of 2026 confirmed."""
    w = firm(pay, name)
    w["co"] = co = {"owner": w["bk"].owner, "cid": w["bk"].cid}
    for n, more in zip(("Synthetic One", "Synthetic Two", "Synthetic Three"), people, strict=False):
        do(w, co, "employee_set", **{**STAFF, "name": n, "vacation_method": "ACCRUED", "start_date": "2026-06-01", "effective_from": "2026-06-01", **more})
    for pack in ("T4127-122", "T4127-123"):  # the rates from January and from July
        do(w, co, "payroll_rates_confirm", pack=pack)
    return w


def taxed(w, period, **tax):
    """Round amounts of income tax in the calculated pay slips, federal and Ontario in cents; the net pay follows. The additional tax that an employee asked for stays."""
    with psycopg.connect(w["inst"].super_url()) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        for code, (federal, ontario) in tax.items():
            n = c.execute("""UPDATE tfai_pay_line l SET result = l.result || jsonb_build_object('tax_federal', %(f)s::bigint, 'tax_ontario', %(o)s::bigint, 'tax', %(f)s::bigint + %(o)s::bigint + x.extra,
                                    'net', (l.result ->> 'gross')::bigint - (l.result ->> 'cpp')::bigint - (l.result ->> 'cpp2')::bigint - (l.result ->> 'ei')::bigint - %(f)s::bigint - %(o)s::bigint - x.extra)
                               FROM (SELECT p.id, (p.result ->> 'tax')::bigint - (p.result ->> 'tax_federal')::bigint - (p.result ->> 'tax_ontario')::bigint AS extra FROM tfai_pay_line p) x, tfai_employee e
                              WHERE x.id = l.id AND e.company_id = l.company_id AND e.id = l.employee_id AND e.code = %(code)s AND l.period_id = %(period)s AND l.state = 'DRAFT'""",
                          {"f": federal, "o": ontario, "code": code, "period": period}).rowcount
            assert n == 1, code


def paid(w, p, amounts=(), **tax):
    """One approved pay run; amounts: (employee, kind, amount) that a person entered for it."""
    period = do(w, w["co"], "payroll_period_open", **p)["period_id"]
    for code, kind, amount in amounts:
        do(w, w["co"], "payroll_amount_set", period_id=period, employee_code=code, kind=kind, amount=amount, reason="Agreed in writing")
    assert drafted(w, p) == period
    taxed(w, period, **tax)
    approve(w, w["co"], period)
    return period


@pytest.fixture(scope="module")
def three(pay):
    """Three employees. E001 earns 5,000.00 since December. E002 earns 3,000.00 since June, asked for 100.00 more tax in every pay, has a benefit of 200.00 in June and a
    bonus of 1,000.00 in July. E003 gets 250.00 a month from which nothing is deducted."""
    w = staffed(pay, "RPA", {"rate": "5000.00", "start_date": "2025-12-01", "effective_from": "2025-12-01"}, {"rate": "3000.00", "extra_tax": "100.00"},
                {"rate": "250.00", "cpp": "EXEMPT", "cpp_reason": "Receives a pension", "ei": "NOT_INSURABLE", "ei_reason": "The CRA ruled so"})
    do(w, w["co"], "employee_sin_set", employee_id=next(e["employee_id"] for e in status(w, w["co"])["employees"] if e["code"] == "E001"), **CIPHER)
    tax = {"E001": (50000, 25000), "E002": (15000, 8000)}
    w["runs"] = [paid(w, LATE, E001=tax["E001"]), paid(w, JUNE, [("E002", "TAXABLE_BENEFIT", "200.00")], **tax), paid(w, JULY, [("E002", "BONUS", "1000.00")], **tax)]
    return w


# the whole year: 5,000.00 pays 280.15 CPP and 81.50 EI; 3,200.00 pays 173.05, and 48.90 of the 3,000.00 in money; 4,000.00 pays 220.65 and 65.20
ALL_OF_THEM = """
  | Regular pay | | 21,500.00
  | Bonus | | 1,000.00
  | Taxable benefits that are not paid in money | | 200.00
S | Gross pay | 14 | 22,700.00
  | Income tax, federal | | 1,800.00
  | Income tax, Ontario | | 910.00
  | Additional income tax | | 200.00
S | Income tax | 22 | 2,910.00
  | CPP contributions | 16 | 1,234.15
  | EI premiums | 18 | 358.60
S | Deductions | | 4,502.75
S | Net pay | | 17,997.25
  | CPP contributions of the employer | 27 | 1,234.15
  | EI premiums of the employer | 19 | 502.04
T | Total tax liability | 80 | 6,238.94
"""
EACH = """
H | E001 Synthetic One | *** *** 286 |
  | Regular pay | | 15,000.00
S | Gross pay | 14 | 15,000.00
  | Income tax, federal | | 1,500.00
  | Income tax, Ontario | | 750.00
S | Income tax | 22 | 2,250.00
  | CPP contributions | 16 | 840.45
  | EI premiums | 18 | 244.50
S | Deductions | | 3,334.95
S | Net pay | | 11,665.05
  | CPP contributions of the employer | 27 | 840.45
  | EI premiums of the employer | 19 | 342.30
T | Total tax liability | 80 | 4,517.70
H | E002 Synthetic Two | |
  | Regular pay | | 6,000.00
  | Bonus | | 1,000.00
  | Taxable benefits that are not paid in money | | 200.00
S | Gross pay | 14 | 7,200.00
  | Income tax, federal | | 300.00
  | Income tax, Ontario | | 160.00
  | Additional income tax | | 200.00
S | Income tax | 22 | 660.00
  | CPP contributions | 16 | 393.70
  | EI premiums | 18 | 114.10
S | Deductions | | 1,167.80
S | Net pay | | 5,832.20
  | CPP contributions of the employer | 27 | 393.70
  | EI premiums of the employer | 19 | 159.74
T | Total tax liability | 80 | 1,721.24
H | E003 Synthetic Three | |
  | Regular pay | | 500.00
S | Gross pay | 14 | 500.00
S | Net pay | | 500.00
H | All employees | |
"""


# ---------------------------------------------------------------- 1. wages and taxes (R-182, R-198)
# 17.9, 17.15
def test_the_report_of_a_year_is_the_sum_of_its_employees_and_the_t4_summary_line_by_line(three):
    for span in ("YEAR", "CALENDAR"):
        t = table(three, "PAYROLL", fiscal_year=2026, span=span)
        assert (t["title"], t["from"], t["to"], "basis" in t, titles(t)) == ("Wages and taxes", "2026-01-01", "2026-12-31", False, ["Item", "T4 box", "Amount"])
        assert rows(t) == page(ALL_OF_THEM)
        assert rows(t, 1) == page(EACH) + page(ALL_OF_THEM)
        # E003 was paid 500.00 in the year and nothing was deducted: no T4 slip, so the Summary has 22,200.00
        assert check(t) == [("The employees add up to the summary, line by line.", True, "Gross pay", "22,700.00", "Sum of the employees", "22,700.00"),
                            ("Gross pay less benefits and deductions is the net pay.", True, "Gross pay less benefits and deductions", "17,997.25", "Net pay", "17,997.25"),
                            ("The total tax liability equals the payment notices.", True, "Pay runs in this report", "6,238.94", "Payment notices, for the CRA", "6,238.94"),
                            ("The net pay equals the payment notices.", True, "Pay runs in this report", "17,997.25", "Payment notices, for the employees", "17,997.25"),
                            *((f"Line {box} equals the draft of the T4 Summary.", True, "This report", v, "T4 Summary", v) for box, v in (
                                ("14", "22,200.00"), ("22", "2,910.00"), ("16", "1,234.15"), ("16A", "0.00"), ("18", "358.60"), ("27", "1,234.15"), ("27A", "0.00"), ("19", "502.04"), ("80", "6,238.94")))]
        assert t["notes"] == [WHEN, NOT_IN, "Employees without a T4 slip, not in the T4 Summary: E003."]


# 17.12
def test_the_day_of_the_pay_decides_and_the_head_names_the_account_and_the_paydays(three):
    number = three["inst"].sql("SELECT (tfai_settings_accepted(%s)).content #>> '{profile,F-013}'", [three["bk"].cid])[0][0] + "RP0001"
    got = {}
    for name, p in {"Q1": {"span": "Q1"}, "MONTH": {"span": "M06"}, "RUN": {"span": "PAY:2026-06-30"}, "DAYS": {"span": "DAYS", "from": "2026-06-15", "to": "2026-07-31"}, "YEAR": {}}.items():
        t = table(three, "PAYROLL", fiscal_year=2026, **p)
        assert t["company"] == "CO-RPA Synthetic" and all(c["ok"] for c in t["checks"]) and len(t["checks"]) == (13 if name == "YEAR" else 4), name
        got[name] = (t["from"], t["to"], t["head"], [x[3] for x in rows(t) if x[1] in ("Gross pay", "Net pay", "Total tax liability")])
    june = ["8,450.00", "6,586.40", "2,299.36"]
    assert got == {"Q1": ("2026-01-01", "2026-03-31", [["Payroll account number", number], ["Paydays", "2026-01-05"]], ["5,000.00", "3,888.35", "1,505.90"]),  # December's work
                   "MONTH": ("2026-06-01", "2026-06-30", [["Payroll account number", number], ["Paydays", "2026-06-30"]], june),
                   "RUN": ("2026-06-30", "2026-06-30", [["Payroll account number", number], ["Paydays", "2026-06-30"]], june),
                   "DAYS": ("2026-06-15", "2026-07-31", [["Payroll account number", number], ["Paydays", "2026-06-30, 2026-07-31"]], ["17,700.00", "14,108.90", "4,733.04"]),
                   "YEAR": ("2026-01-01", "2026-12-31", [["Payroll account number", number], ["Paydays", "2026-01-05, 2026-06-30, 2026-07-31"]], ["22,700.00", "17,997.25", "6,238.94"])}
    # the page offers the paydays, the newest first; a pay run is compared with the one before it
    r = ask(three, "PAYROLL", fiscal_year=2026, span="PAY:2026-07-31", compare="BEFORE")
    assert (r["books"], r["form"]["paydays"], titles(r["table"])) == ("PAY", ["2026-07-31", "2026-06-30", "2026-01-05"], ["Item", "T4 box", "Amount", "2026-06-30", "Net change"])
    assert next(x for x in rows(r["table"]) if x[1] == "Net pay") == ["S", "Net pay", "", "7,522.50", "6,586.40", "936.10"]


# 17.18, for the two reports of the payroll: a figure opens the pay runs and the employees behind it
@pytest.mark.parametrize("report", ["PAYROLL", "PAYROLL_BENEFITS"])
def test_every_figure_opens_the_pay_runs_behind_it(three, report):
    p = {"fiscal_year": 2026}
    people = {e["employee_id"]: e["code"] for e in status(three, three["co"])["employees"]}
    seen = 0
    for r, c, v in figures(table(three, report, **p)):
        f = press(three, report, r, c, **p)
        assert (f["figure"], f["sum"], sum(x["amount"] for x in f["rows"]), f["count"]) == (v, v, v, len(f["rows"])), (r, c)
        assert all("entry_no" not in x and x["ref"]["period_id"] in three["runs"] and x["ref"]["employee_id"] in people and x["says"].startswith("Pay run 20") for x in f["rows"]), r
        seen += 1
    assert seen > 40
    if report == "PAYROLL":
        r, c, _ = next(x for x in figures(table(three, report, **p)) if x[0]["k"] == "SUM:GROSS")
        f = press(three, report, r, c, **p)
        assert sorted((x["day"], x["says"], x["party"], x["amount"]) for x in f["rows"]) == [
            ("2026-01-05", "Pay run 2025-12-01 to 2025-12-31", "Synthetic One", 500000),
            *((day, says, n, v) for day, says, two in (("2026-06-30", "Pay run 2026-06-01 to 2026-06-30", 320000), ("2026-07-31", "Pay run 2026-07-01 to 2026-07-31", 400000))
              for n, v in (("Synthetic One", 500000), ("Synthetic Three", 25000), ("Synthetic Two", two)))]


# 17.13
def test_the_month_with_a_benefit_that_is_not_paid_in_money(pay):
    w = staffed(pay, "RPB", {"rate": "5000.00"})
    paid(w, JUNE, [("E001", "TAXABLE_BENEFIT", "200.00")], E001=(50000, 25000))
    t = table(w, "PAYROLL", fiscal_year=2026, span="M06")
    want = page("""
  | Regular pay | | 5,000.00
  | Taxable benefits that are not paid in money | | 200.00
S | Gross pay | 14 | 5,200.00
  | Income tax, federal | | 500.00
  | Income tax, Ontario | | 250.00
S | Income tax | 22 | 750.00
  | CPP contributions | 16 | 292.05
  | EI premiums | 18 | 81.50
S | Deductions | | 1,123.55
S | Net pay | | 3,876.45
  | CPP contributions of the employer | 27 | 292.05
  | EI premiums of the employer | 19 | 114.10
T | Total tax liability | 80 | 1,529.70
""")
    assert rows(t) == want and [c["ok"] for c in t["checks"]] == [True] * 4
    # the file has the same figures
    _, spec = order(w, "PAYROLL", fiscal_year=2026, span="M06")
    assert [[c[0], c[1] or "", c[2]] for c in spec["sheets"][0]["rows"]] == [[x[1], x[2], round(float(x[3].replace(",", "")) * 100)] for x in want]
    assert spec["head"][-2] == ["Paydays", "2026-06-30"] and "Basis" not in dict(spec["head"])
    # 17.16: the payment notice was changed afterwards, by one cent for the CRA; the check that failed stands first, with both amounts, on the page and in the file
    with psycopg.connect(w["inst"].super_url()) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        n = c.execute("UPDATE tfai_output SET spec = jsonb_set(spec, '{sheets,1,rows,0,4}', '152969') WHERE company_id = %s AND report = 'PAYMENT_NOTICE' AND spec #>> '{sheets,1,rows,0,4}' = '152970'", [w["bk"].cid]).rowcount
        assert n == 1
    t = table(w, "PAYROLL", fiscal_year=2026, span="M06")
    assert check(t)[0] == ("The total tax liability equals the payment notices.", False, "Pay runs in this report", "1,529.70", "Payment notices, for the CRA", "1,529.69")
    assert [c["ok"] for c in t["checks"]] == [False, True, True, True] and rows(t) == want
    _, spec = order(w, "PAYROLL", fiscal_year=2026, span="M06")
    assert (spec["checks"][0]["ok"], spec["checks"][0]["a"], spec["checks"][0]["b"]) == (False, 152970, 152969)


def test_wages_that_were_paid_before_the_payroll_was_kept_here(pay):
    w = staffed(pay, "RPC", {"start_date": "2026-01-01", "effective_from": "2026-01-01"})
    do(w, w["co"], "payroll_opening_set", employee_code="E001", until="2026-05-31", gross="20000.00", cpp="1000.00", cpp2="0", ei="326.00", tax="3000.00", net="15674.00", pensionable="20000.00", insurable="20000.00",
       vacation_balance="0")
    paid(w, JUNE, E001=(40000, 20000))
    # 4,000.00 in June pays 220.65 CPP and 65.20 EI; the employer's share of the time before is the same CPP and 1.4 times the EI, 456.40
    t = table(w, "PAYROLL", fiscal_year=2026)
    assert rows(t) == page("""
  | Regular pay | | 4,000.00
  | Wages before the payroll was kept here | | 20,000.00
S | Gross pay | 14 | 24,000.00
  | Income tax, federal | | 400.00
  | Income tax, Ontario | | 200.00
  | Income tax before the payroll was kept here | | 3,000.00
S | Income tax | 22 | 3,600.00
  | CPP contributions | 16 | 1,220.65
  | EI premiums | 18 | 391.20
S | Deductions | | 5,211.85
S | Net pay | | 18,788.15
  | CPP contributions of the employer | 27 | 1,220.65
  | EI premiums of the employer | 19 | 547.68
T | Total tax liability | 80 | 6,980.18
""")
    assert all(c["ok"] for c in t["checks"]) and check(t)[2][3:] == ("1,197.78", "Payment notices, for the CRA", "1,197.78")
    # a part of the year cannot be taken out of one sum: the report says so and shows June alone
    t = table(w, "PAYROLL", fiscal_year=2026, span="Q2")
    assert next(x[3] for x in rows(t) if x[1] == "Gross pay") == "4,000.00" and t["notes"] == [WHEN, "The wages before the payroll was kept here are known as one sum until 2026-05-31. They are not in this report.", NOT_IN]
    b = rows(table(w, "PAYROLL_BENEFITS", fiscal_year=2026))
    assert b[1:4] == page("""
S | CPP contributions | | 1 | 1,220.65
  | Figures before the payroll was kept here, until 2026-05-31 | 2026-05-31 | | 1,000.00
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 220.65
""")
    # a pay run that nobody approved is not in the report, and the report says so
    drafted(w, JULY)
    t = table(w, "PAYROLL", fiscal_year=2026, span="Q3")
    assert (t["empty"], t["notes"][-1]) == ("No wages were paid from 2026-07-01 to 2026-09-30.", "Pay runs of these days that are not approved and not in this report: 1.")


# ---------------------------------------------------------------- 2. benefits and deductions (R-182)
# 17.10
def test_each_kind_with_its_pay_runs_and_an_employee_without_any(three):
    t = table(three, "PAYROLL_BENEFITS", fiscal_year=2026)
    assert titles(t) == ["Employee and kind", "Payday", "Pay runs", "Amount"]
    assert rows(t) == page("""
H | E001 Synthetic One | | |
S | CPP contributions | | 3 | 840.45
  | Pay run 2025-12-01 to 2025-12-31 | 2026-01-05 | | 280.15
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 280.15
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 280.15
S | EI premiums | | 3 | 244.50
  | Pay run 2025-12-01 to 2025-12-31 | 2026-01-05 | | 81.50
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 81.50
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 81.50
S | Income tax | | 3 | 2,250.00
  | Pay run 2025-12-01 to 2025-12-31 | 2026-01-05 | | 750.00
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 750.00
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 750.00
H | E002 Synthetic Two | | |
S | Taxable benefits that are not paid in money | | 1 | 200.00
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 200.00
S | CPP contributions | | 2 | 393.70
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 173.05
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 220.65
S | EI premiums | | 2 | 114.10
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 48.90
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 65.20
S | Income tax | | 2 | 460.00
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 230.00
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 230.00
S | Additional income tax | | 2 | 200.00
  | Pay run 2026-06-01 to 2026-06-30 | 2026-06-30 | | 100.00
  | Pay run 2026-07-01 to 2026-07-31 | 2026-07-31 | | 100.00
H | E003 Synthetic Three | | |
  | No benefits and no deductions | | |
T | Benefits of all employees | | | 200.00
T | Deductions of all employees | | | 4,502.75
""")
    assert check(t) == [("The deductions are the gross pay in money less the net pay.", True, "Deductions", "4,502.75", "Gross pay in money less net pay", "4,502.75")]


# 17.10: a period without payroll says so in a sentence, and so does its file
@pytest.mark.parametrize("report", ["PAYROLL", "PAYROLL_BENEFITS"])
def test_a_period_without_any_pay_is_stated_in_a_sentence(three, report):
    t = table(three, report, fiscal_year=2026, span="Q4")
    assert (t["empty"], t["checks"], t["head"][1]) == ("No wages were paid from 2026-10-01 to 2026-12-31.", [], ["Paydays", "-"])
    # nothing of December's work stands in the year in which it was done
    assert table(three, report, fiscal_year=2025)["empty"] == "No wages were paid from 2025-01-01 to 2025-12-31."
    _, spec = order(three, report, fiscal_year=2026, span="Q4")
    assert "No wages were paid from 2026-10-01 to 2026-12-31." in spec["notes"]
