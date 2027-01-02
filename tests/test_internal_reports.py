# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the internal reports (banking 0068: pack_run.sql; R-183 and R-272; criteria 17.4 and 17.27 to 17.29; field rules F-512 and F-521): the nine
parts of the invented year of tests/test_book_reports.py, worked out here by hand, and every figure of them opened as the page does it; a quarter, a part that is
running, a year that has ended and one that is closed; the next ninety days with invoices, bills, wages, deductions, GST/HST, a card and a recurring invoice; the
entries that deserve a second look and the ordinary ones beside them; the account of the owners; which numbers a sentence may hold; the way of a text from the AI
to its release; the file; who may do what. The page has its tests in worker/test/pack.test.mjs, the speed in tests/test_book_speed.py.
Every name, number and amount is made up; every expected value is worked out here by hand."""
import json
from datetime import date, datetime, timedelta, timezone

import pytest

from .platform_world import platform
from .test_bill_papers import acc, booked, firm, owed
from .test_book_accounts import journal
from .test_book_reports import (
    END,
    check,
    invented,
    page,
    rows,
    table,
    text,
    titles,
)
from .test_change_over import firm as outside
from .test_ledger_book import bank, lock
from .test_owed_entries import JUNE, drafted
from .test_pay_reports import JULY, paid, staffed, taxed
from .test_rights import ai, by, me
from .test_sale_papers import customer, invoice, leave, row, sale
from .test_settings_papers import steps
from .test_settle_papers import company, confirm, given, money, settle
from .test_trade_records import add, call, faults
from .test_transactions import enter, no, out, part, rec, use
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp15_registers import made, put
from .test_year_end import next_year

GET, MAKE, TEXT = "internal_report", "internal_report_make", "internal_report_text"
PARTS = {"YEAR": "The year on one page", "MONTHS": "Months", "COSTS": "Costs", "CUSTOMERS": "Customers", "CASH": "Cash", "OPEN": "Open amounts", "TAX": "Tax and HST to set aside",
         "OWNER": "The owner's account", "ODD": "Unusual entries"}
NOT_THEN = "There are no figures for the earlier period. The comparison is left out."
LATER = "The next 90 days stand in the report of the part of the fiscal year that is running."
DOUBLE = "Two entries of the same kind with the same name and the same amount within ten days"
WEEKEND = "A journal entry of a person on a Saturday or Sunday"
ROUND = "Full thousands entered by hand, without a bank line and without an invoice or receipt"
SIDE = "The balance stands on the unusual side"


@pytest.fixture(scope="module")
def irp(tmp_path_factory, bootstrapped):
    """The installation of these tests. Every test sets the clock itself and has a company of its own."""
    w = made(tmp_path_factory, "irp", ledger=False, accept=False)
    w["inst"].as_delivered()
    return w


@pytest.fixture(scope="module")
def ira(irp):
    """The invented year, read on its last day; no test changes anything in it."""
    at(irp["inst"], END)
    return invented(irp, "IRA")


def on(w, *day):
    at(w["inst"], datetime(*day, 15, tzinfo=timezone.utc))


def into(w, day, amount, *parts, what):
    return enter(w, "IN", {**out(w, day, amount, *parts), "what": what})


def spend(w, day, amount, account, what, **more):
    return enter(w, "OUT", out(w, day, amount, part(w, account), what=what, **more))


def answer(w, **p):
    return web(w, GET, **{"fiscal_year": 2026, **p})


def pack(w, name="YEAR", **p):
    """One part of the internal reports as its page reads it."""
    r = answer(w, part=name, **p)
    assert r["faults"] == [] and "stop" not in r, r
    return r["report"]


def lead(b):
    x = b["lead"]
    return x["says"], text(x["value"], x["type"]), x.get("name")


def weeks(day, *cells):
    """The thirteen weeks from a day on, each with what stands beside it."""
    first = date.fromisoformat(day)
    return [["", f"{first + timedelta(days=7 * n)} to {first + timedelta(days=min(7 * n + 6, 90))}", *c] for n, c in enumerate(cells)]


def opened(w, b, **year):
    """Every figure of a part that can be pressed is opened as the page does it; how many there were. A figure of a report opens with the same amount, an entry with its
    number, and a figure that is explained further down in the same part has its place there."""
    anchors = {r["h"] for s in b["sheets"] for r in s["rows"] if r.get("h")}
    n = 0
    for s in b["sheets"]:
        for r in s["rows"]:
            assert len(r["c"]) == len(r["l"]) == len(s["columns"]), (b["part"], s["name"], r)
            for v, x in zip(r["c"], r["l"], strict=True):
                if x is None:
                    continue
                n, where = n + 1, (b["part"], s["name"], r["c"], x)
                if "h" in x:
                    assert x["h"] in anchors, where
                elif "e" in x:
                    assert rec(w, x["e"])["no"] == x["e"], where
                elif "a" in x and "k" in x:
                    f = web(w, "book_report", **year, **b["asks"][x["a"]], line=x["k"], col=x["c"], **({"when": x["w"]} if "w" in x else {}))
                    assert f["faults"] == [] and f["figure"]["sum"] == v, (where, f.get("figure"))
                elif "a" in x:
                    assert "table" in web(w, "book_report", **year, **b["asks"][x["a"]]), where
                else:
                    assert x.get("t") == "TAX" or x["kind"] in ("WAGES", "STAFF", "REMITTANCE", "HST", "TAX", "LOAN", "RECURRING", "DIVIDEND", "PLAN"), where
    return n


Y2026 = {"fiscal_year": 2026, "period_end": "2026-12-31"}

# ---------------------------------------------------------------- 1. the nine parts of the invented year (R-183, R-272)
MONTHS = """
  | 2026-01 |     0.00 |     0.00 |     0.00
  | 2026-02 |     0.00 |     0.00 |     0.00
  | 2026-03 | 1,000.00 |   300.00 |   700.00
  | 2026-04 |     0.00 |     0.00 |     0.00
  | 2026-05 | 2,000.00 |     0.00 | 2,000.00
  | 2026-06 |   200.00 |    12.00 |   188.00
  | 2026-07 |     0.00 |    50.00 |   -50.00
  | 2026-08 |   500.00 |     0.00 |   500.00
  | 2026-09 |  -100.00 |     0.00 |  -100.00
  | 2026-10 |     0.00 |     0.00 |     0.00
  | 2026-11 |     0.00 |   800.00 |  -800.00
  | 2026-12 |     0.00 |   200.00 |  -200.00
T | Total   | 3,600.00 | 1,362.00 | 2,238.00
"""
COSTS = """
  | 8910 | Rent                   |   800.00 |  58.7
  | 8810 | Office                 |   300.00 |  22.0
  | 8590 | Bad debts              |   200.00 |  14.7
  | 9200 | Travel                 |    50.00 |   3.7
  | 8710 | Bank fees and interest |    12.00 |   0.9
S |      | Costs                  | 1,362.00 | 100.0
"""
CUSTOMERS = """
  | Birch Synthetic   | 2,000.00 |  55.6
  | Maple Synthetic   |   900.00 |  25.0
  | Dogwood Synthetic |   500.00 |  13.9
  | Cedar Synthetic   |   200.00 |   5.6
T | Total             | 3,600.00 | 100.0
"""
CASH = """
S | Cash and bank at the beginning |  |  |  |  | 0.00
  | 2026-01 |     0.00 |      0.00 | 11,000.00 | 11,000.00 | 11,000.00
  | 2026-02 |     0.00 | -2,000.00 |      0.00 | -2,000.00 |  9,000.00
  | 2026-03 |     0.00 |      0.00 |      0.00 |      0.00 |  9,000.00
  | 2026-04 |   791.00 |      0.00 |      0.00 |    791.00 |  9,791.00
  | 2026-05 |     0.00 |      0.00 |      0.00 |      0.00 |  9,791.00
  | 2026-06 | 1,118.00 |      0.00 |      0.00 |  1,118.00 | 10,909.00
  | 2026-07 |   -56.50 |      0.00 |      0.00 |    -56.50 | 10,852.50
  | 2026-08 |   500.00 |      0.00 |      0.00 |    500.00 | 11,352.50
  | 2026-09 |     0.00 |      0.00 |      0.00 |      0.00 | 11,352.50
  | 2026-10 |   300.00 |      0.00 |      0.00 |    300.00 | 11,652.50
  | 2026-11 |   -50.00 |      0.00 |      0.00 |    -50.00 | 11,602.50
  | 2026-12 |     0.00 |      0.00 |   -500.00 |   -500.00 | 11,102.50
"""


# 17.4
def test_the_nine_parts_of_the_invented_year(ira):
    r = answer(ira, part="ALL")
    assert [(p["part"], p["title"], "text" in p) for p in r["parts"]] == [(k, v, False) for k, v in PARTS.items()] and "made" not in r and "stop" not in r
    f = r["form"]
    assert [f[k] for k in ("span", "part", "fiscal_year", "from", "to", "end", "running")] == ["YEAR", "ALL", 2026, "2026-01-01", "2026-12-31", "2026-12-31", True]
    b = {x["part"]: x for x in r["reports"]}
    assert list(b) == list(PARTS) and all(x["title"] == PARTS[k] and x["text"] == {"version_no": 0, "sentences": []} for k, x in b.items())
    assert all(pack(ira, k) == x for k, x in b.items())  # one part alone is the same

    x = b["YEAR"]
    assert titles(x) == ["Figure", "Amount", "2025-12-31", "Net change"] and lead(x) == ("Profit before income tax", "2,238.00", None) and x["notes"] == [NOT_THEN]
    assert rows(x) == page("""
  | Income                   |  3,600.00 |      |
  | Costs                    |  1,362.00 |      |
S | Profit before income tax |  2,238.00 |      |
  | Cash and bank at the end | 11,102.50 | 0.00 | 11,102.50
  | Tax to set aside         |    489.25 |      |
""")
    assert check(x) == [("Both sides of the balance sheet are equal.", True, "Assets", "14,132.50", "Liabilities and equity", "14,132.50")]
    x = b["MONTHS"]
    assert titles(x) == ["Month", "Income", "Costs", "Profit before income tax"] and rows(x) == page(MONTHS) and lead(x) == ("Month with the highest profit", "2,000.00", "2026-05")
    x = b["COSTS"]
    assert titles(x) == ["CRA code", "Cost", "Amount", "Share in percent"] and rows(x) == page(COSTS) and lead(x) == ("Largest cost", "800.00", "Rent")
    assert x["notes"] == [NOT_THEN, "Income tax is not among these costs."]
    x = b["CUSTOMERS"]
    assert titles(x) == ["Customer", "Income", "Share in percent"] and rows(x) == page(CUSTOMERS) and lead(x) == ("Largest share of the income", "55.6", "Birch Synthetic") and x["counts"] == [4]
    x = b["OPEN"]
    assert [s["name"] for s in x["sheets"]] == ["Aged receivables", "Aged payables"] and lead(x) == ("Customers owe the company", "1,030.00", None)
    for n, report in enumerate(("AR_AGING", "AP_AGING")):
        assert rows(x, n) == rows(table(ira, report, view="SHORT", **Y2026))
    assert rows(x, 1)[-1][-1] == "904.00"
    x = b["OWNER"]
    assert ([s["rows"] for s in x["sheets"]], lead(x)) == ([[], []], ("The company owes the owners", "0.00", None))


# 17.4: the money of the year and of the next ninety days. On the day: GST/HST that was due with the third quarter (91.00 + 286.00 - 19.50), a bill and an invoice that are late, the refund of the
# fourth quarter (104.00 + 26.00) four weeks after 1 February 2027, and the income tax: 2,238.00 at 9 percent and 3.2 percent up to June, 2.2 percent from July
def test_the_cash_of_the_invented_year_and_of_the_next_ninety_days(ira):
    x = pack(ira, "CASH")
    assert titles(x) == ["Month", "Operating activities", "Investing activities", "Financing activities", "Net change", "Cash and bank at the end"] and rows(x) == page(CASH)
    assert check(x) == [("The closing balance equals the bank and cash accounts.", True, "Closing balance", "11,102.50", "Bank and cash accounts", "11,102.50")]
    still = ("0.00", "0.00", "10,871.00")
    after = ("0.00", "0.00", "11,001.00")
    assert rows(x, 1) == [["S", "Cash and bank today", "", "", "11,102.50"], *weeks("2026-12-31", ("0.00", "357.50", "10,745.00"), ("0.00", "904.00", "9,841.00"), ("1,030.00", "0.00", "10,871.00"),
                          still, still, still, still, still, ("130.00", "0.00", "11,001.00"), after, after, after, ("0.00", "261.75", "10,739.25"))]
    assert rows(x, 2) == page(f"""
H |            | 2026-12-31 to 2027-01-06 |                               |          |        |
  | 2026-12-31 | GST/HST                  |                               |          | 357.50 | Overdue
H |            | 2027-01-07 to 2027-01-13 |                               |          |        |
  | 2027-01-07 | Bill                     | Pine Properties PP-11         |          | 904.00 | Overdue
H |            | 2027-01-14 to 2027-01-20 |                               |          |        |
  | 2027-01-14 | Invoice                  | Birch Synthetic {ira["birch"]} | 1,030.00 |        | Overdue
H |            | 2027-02-25 to 2027-03-03 |                               |          |        |
  | 2027-03-01 | GST/HST                  |                               |   130.00 |        | Estimate
H |            | 2027-03-25 to 2027-03-31 |                               |          |        |
  | 2027-03-31 | Income tax               |                               |          | 261.75 | Estimate
""")
    assert lead(x) == ("Lowest balance of the next 90 days", "9,841.00", "2027-01-07 to 2027-01-13") and x["counts"] == [90, 13] and LATER not in x["notes"]
    assert [r["l"][4] for r in x["sheets"][2]["rows"] if r["c"][1] in ("GST/HST", "Income tax") and r["l"][4]] == [{"kind": "HST", "ref": "2026-09-30"}, {"kind": "TAX", "ref": "2026-12-31"}]


def test_the_tax_to_set_aside_and_the_unusual_entries_of_the_invented_year(ira):
    x = pack(ira, "TAX")
    assert lead(x) == ("To set aside", "489.25", None) and x["notes"] == ["The income tax of a running year is an estimate from the profit to date. The CPA works out the tax of the return."]
    assert rows(x) == page("""
  | HST                                | In the books         |            | 227.50
  | Income tax of the fiscal year 2026 | Not in the books yet | 2027-03-31 | 261.75
T | To set aside                       |                      |            | 489.25
""")
    assert rows(x, 1) == page("  | 2026 | 2026-12-31 | 2,238.00 | 11.70 | Estimate, small business rate | 261.75 | 0.00 | 261.75 | 2027-03-31")
    x = pack(ira, "ODD")
    assert [[r[1], r[2], *r[4:]] for r in rows(x)] == [
        [ROUND, "2026-02-02", "", "Laptop of the shop", "", "2,000.00"], [ROUND, "2026-01-10", "", "Loan of the bank", "", "10,000.00"], [ROUND, "2026-01-05", "", "Shares paid in by the owner", "", "1,000.00"]]
    assert (x["sheets"][1]["rows"], lead(x), x["counts"]) == ([], ("Entries and accounts to look at", "3", None), [3, 3])


# 17.4: every figure comes from the ledger and opens there
def test_every_figure_of_the_nine_parts_opens(ira):
    n = {k: opened(ira, pack(ira, k), **Y2026) for k in PARTS}
    # income, costs, profit, cash with its two other figures and the tax; thirteen rows of three; six costs; five rows; the opening, twelve months of five, the three balances before the first item ...
    assert (n["YEAR"], n["MONTHS"], n["COSTS"], n["CUSTOMERS"], n["OWNER"], n["ODD"], n["TAX"]) == (7, 39, 6, 5, 0, 6, 3)
    assert n["CASH"] > 80 and n["OPEN"] > 8


# 17.4: a quarter that is over: no outlook, its own months, the balances of its last day
def test_a_quarter_has_its_own_figures(ira):
    b = {x["part"]: x for x in answer(ira, part="ALL", span="Q2")["reports"]}
    assert rows(b["YEAR"]) == page("""
  | Income                   |  2,200.00
  | Costs                    |     12.00
S | Profit before income tax |  2,188.00
  | Cash and bank at the end | 10,909.00
  | Tax to set aside         |    714.78
""")  # HST 130.00 + 260.00 + 26.00 - 39.00 = 377.00; the tax on the profit of half a year, 2,888.00, is 337.78
    assert rows(b["MONTHS"]) == page("""
  | 2026-04 |     0.00 |  0.00 |     0.00
  | 2026-05 | 2,000.00 |  0.00 | 2,000.00
  | 2026-06 |   200.00 | 12.00 |   188.00
T | Total   | 2,200.00 | 12.00 | 2,188.00
""")
    assert rows(b["COSTS"]) == page("  | 8710 | Bank fees and interest | 12.00 | 100.0\nS |  | Costs | 12.00 | 100.0")
    assert rows(b["CUSTOMERS"]) == page("  | Birch Synthetic | 2,000.00 | 90.9\n  | Cedar Synthetic | 200.00 | 9.1\nT | Total | 2,200.00 | 100.0")
    assert [r[1] for r in rows(b["CASH"])] == ["Cash and bank at the beginning", "2026-04", "2026-05", "2026-06"] and rows(b["CASH"])[0][-1] == "9,000.00"
    assert len(b["CASH"]["sheets"]) == 1 and LATER in b["CASH"]["notes"] and lead(b["CASH"]) == ("Cash and bank at the end", "10,909.00", None)
    assert rows(b["TAX"])[0] == ["", "HST", "In the books", "", "377.00"] and rows(b["TAX"], 1)[0][2:4] == ["2026-06-30", "2,888.00"]
    assert rows(b["ODD"]) == [] and b["ODD"]["counts"] == [0, 0]
    assert all(opened(ira, x, **Y2026) or k in ("OWNER", "ODD") for k, x in b.items())
    assert rows(pack(ira, "MONTHS", span="M05")) == page("  | 2026-05 | 2,000.00 | 0.00 | 2,000.00\nT | Total | 2,000.00 | 0.00 | 2,000.00")


# ---------------------------------------------------------------- 2. the days of a report (F-512)
def test_the_part_that_is_running_ends_today_and_income_tax_is_no_cost(irp):
    on(irp, 2026, 8, 12)
    w = firm(irp, "IRB")
    into(w, "2026-01-05", "5000.50", part(w, "Common shares"), what="Shares paid in")
    into(w, "2026-02-10", "1000.00", part(w, "Sales and services", tax="0"), what="Sold at the market")
    spend(w, "2026-03-10", "100.00", "Office", "Paper")
    journal(w, "2026-06-30", "50.00", acc(w, "Income tax"), acc(w, "Income tax owed"), "Income tax of the first half")
    r = web(w, GET)  # without a year: the one of today
    f = r["form"]
    assert [f[k] for k in ("fiscal_year", "from", "to", "end", "running", "part")] == [2026, "2026-01-01", "2026-08-12", "2026-12-31", True, "YEAR"]
    x = r["report"]
    assert x["asks"]["P"] == {"report": "PROFIT_LOSS", "span": "DAYS", "from": "2026-01-01", "to": "2026-08-12", "compare": "YEAR"}
    # 900.00 at 9 percent and the rate of Ontario for the year 2026 is 105.26; 50.00 of it stand in the books
    assert rows(x) == page("""
  | Income                   | 1,000.00
  | Costs                    |   100.00
S | Profit before income tax |   900.00
  | Cash and bank at the end | 5,900.50
  | Tax to set aside         |   105.26
""")
    assert rows(pack(w, "TAX")) == page("""
  | Income tax owed                    | In the books         |            |  50.00
  | Income tax of the fiscal year 2026 | Not in the books yet | 2027-03-31 |  55.26
T | To set aside                       |                      |            | 105.26
""")
    x = pack(w, "MONTHS")
    assert [r[1] for r in rows(x)] == [*(f"2026-{m:02}" for m in range(1, 9)), "Total"] and rows(x)[5] == ["", "2026-06", "0.00", "0.00", "0.00"] and rows(x)[-1] == ["T", "Total", "1,000.00", "100.00", "900.00"]
    x = pack(w, "CASH")
    assert rows(x, 1)[1:] == weeks("2026-08-12", *[("0.00", "0.00", "5,900.50")] * 13) and rows(x, 2) == []  # nothing is known of the next weeks
    assert all(opened(w, pack(w, k), **Y2026) or k == "OWNER" for k in PARTS)
    for span, says in (("Q4", "This part of the fiscal year has not begun."), ("M09", "This part of the fiscal year has not begun.")):
        r = answer(w, span=span)
        assert [(x["field"], x["rule"], x["says"]) for x in r["faults"]] == [("span", "F-512", says)] and "report" not in r
        assert faults(call(w, MAKE, fiscal_year=2026, span=span)) == {"span": says}
    assert answer(w, span="M08")["form"]["running"] is True and answer(w, span="Q2")["form"]["running"] is False
    for p, field in (({"span": "H1"}, "span"), ({"span": "M13"}, "span"), ({"part": "PROFIT"}, "part")):
        assert no(call(w, GET, fiscal_year=2026, **p)) == ("E-INPUT", field)


# a first fiscal year that does not begin on the first of a month and is no whole year
def test_a_short_year_has_only_the_parts_that_are_in_it(irp):
    at(irp["inst"], END)
    year = {"F-052": "2026-02-15", "F-053": "2026-06-30", "F-054": "SHORT", "F-056": "OPEN"}
    w = company(irp, "IRC", end="2026-06-30", periods=(year,), fye=(6, 30), first=2026)
    spend(w, "2026-06-20", "20.00", "Office", "Paper")
    assert [r[1] for r in rows(pack(w, "MONTHS"))] == ["2026-02-15 to 2026-03-14", "2026-03-15 to 2026-04-14", "2026-04-15 to 2026-05-14", "2026-05-15 to 2026-06-14", "2026-06-15 to 2026-06-30", "Total"]
    assert [answer(w, span="Q2")["form"][k] for k in ("from", "to", "end")] == ["2026-05-15", "2026-06-30", "2026-06-30"]
    for span in ("Q3", "M06"):
        assert [(x["rule"], x["says"]) for x in answer(w, span=span)["faults"]] == [("F-512", "The fiscal year has no such part.")]


def test_a_year_in_wave_has_no_internal_reports(irp):
    w = outside(irp, "IRD")
    at(irp["inst"], END)
    r = answer(w, fiscal_year=2025)
    assert r["stop"] == "The books of this year are kept in Wave. The internal reports need books that are kept here." and len(r["parts"]) == 9 and "report" not in r
    for tool, p in ((MAKE, {}), (TEXT, {"action": "WRITE", "part": "YEAR", "version_no": 0, "sentences": ["Nothing."]})):
        assert no(call(w, tool, fiscal_year=2025, **p)) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS")


# 17.4 and 17.27: the year after, against the same days of the year before; the year that has ended; the year that is closed
def test_a_year_that_has_ended_and_one_that_is_closed(irp):
    at(irp["inst"], END)
    w = firm(irp, "IRE")
    into(w, "2026-01-05", "5000.50", part(w, "Common shares"), what="Shares paid in")
    into(w, "2026-01-15", "1000.00", part(w, "Sales and services", tax="0"), what="Sold at the market")
    spend(w, "2026-01-20", "100.00", "Office", "Paper")
    spend(w, "2026-01-25", "300.00", "Rent", "Rent of January")
    on(irp, 2027, 2, 10)
    next_year(w)
    spend(w, "2027-01-15", "250.00", "Office", "Paper")
    spend(w, "2027-02-01", "310.00", "Rent", "Rent of January")

    now = {"fiscal_year": 2027, "period_end": "2027-12-31"}
    x = pack(w, **now)
    assert titles(x) == ["Figure", "Amount", "2026-01-01 to 2026-02-10", "Net change"] and x["notes"] == []
    # the profit of 2026, 600.00, asks for 70.18 of income tax; the running year has a loss
    assert rows(x) == page("""
  | Income                   |     0.00 | 1,000.00 | -1,000.00
  | Costs                    |   560.00 |   400.00 |    160.00
S | Profit before income tax |  -560.00 |   600.00 | -1,160.00
  | Cash and bank at the end | 5,040.50 | 5,600.50 |   -560.00
  | Tax to set aside         |    70.18 |    70.18 |      0.00
""")
    y = pack(w, "COSTS", **now)  # the largest change stands first
    assert titles(y) == ["CRA code", "Cost", "Amount", "2026-01-01 to 2026-02-10", "Net change", "Share in percent"] and lead(y) == ("Largest change", "150.00", "Office")
    assert rows(y) == page("""
  | 8810 | Office | 250.00 | 100.00 | 150.00 |  44.6
  | 8910 | Rent   | 310.00 | 300.00 |  10.00 |  55.4
S |      | Costs  | 560.00 | 400.00 | 160.00 | 100.0
""")
    assert opened(w, x, **now) == 13 and opened(w, y, **now) == 9

    x = pack(w, "CASH")  # the year 2026 has ended
    assert (answer(w)["form"]["running"], len(x["sheets"]), LATER in x["notes"], lead(x)[:2]) == (False, 1, True, ("Cash and bank at the end", "5,600.50"))
    s = steps(w)["REPORT_TEXT"]  # its comments are the last work of the AI
    assert (s["work"], len(s["items"])) == ({"COMMENT": 1}, 1) and "2026" in s["items"][0]["name"]
    assert w["inst"].call(w["bk"].owner, TEXT, company_id=w["bk"].cid, action="WRITE", part="YEAR", version_no=0, fiscal_year=2026, sentences=["The profit before income tax is 600.00."])["outcome"] == "RECORDED"
    s = steps(w)["REPORT_TEXT"]
    assert (s["open"], s["items"]) == (0, [])

    lock(w, "2026-01-01", "2026-12-31")
    shut = "The fiscal year is closed. The tax of its parts is not estimated; choose the whole year."
    x = pack(w, "TAX", span="Q1")
    assert (x["notes"], x["sheets"], "lead" in x) == ([shut], [], False)
    x = pack(w, span="Q1")
    assert rows(x)[-1] == ["", "Tax to set aside", ""] and shut in x["notes"] and rows(x)[2][2] == "600.00"
    assert rows(pack(w))[-1][:3] == ["", "Tax to set aside", "0.00"]  # the whole year: what the books say


# ---------------------------------------------------------------- 3. the next ninety days (R-272)
# 17.28
def test_everything_known_of_the_next_ninety_days_stands_on_its_day(irp):
    """One employee with 4,000.00 a month: net 3,264.15, and 1,047.78 of deductions with the employer's share (twice 220.65, 65.20, 91.28, and 450.00 of tax). GST/HST of the second quarter:
    260.00 less 104.00; what belongs to the third is due after these ninety days."""
    at(irp["inst"], END)
    w = staffed(irp, "IRF", {})
    into(w, "2026-01-05", "50000.00", part(w, "Common shares"), what="Shares paid in")
    paid(w, JUNE, E001=(30000, 15000))
    spend(w, "2026-06-30", "3264.15", "Wages owed", "Wages of June")
    taxed(w, drafted(w, JULY), E001=(30000, 15000))
    on(irp, 2026, 7, 10)
    maple, birch = customer(w, "Maple Synthetic"), customer(w, "Birch Synthetic")
    late = leave(w, invoice(w, maple, row("Design", "2000.00"), date="2026-05-20", due="2026-06-19"))
    soon = leave(w, invoice(w, birch, row("Advice", "1000.00"), date="2026-07-02", due="2026-08-01"))
    booked(w, "Pine Properties", "904.00", "2026-05-15", "PP-12", "Rent", net="800.00", tax="104.00", due_date="2026-06-15", lines=[("Rent of the office", "800.00")])
    booked(w, "Oak Office Supplies", "339.00", "2026-07-03", "OO-2", net="300.00", tax="39.00", due_date="2026-08-15")
    enter(w, "OUT", {**out(w, "2026-07-08", "113.00", part(w, "Office"), what="Paper with the card"), "account": money(w, "Corporate card")})
    leave(w, sale(w, "PLAN", customer=birch["id"], lines=[row("Hosting", "50.00")], first="2026-08-05"))

    x = pack(w, "CASH")
    calm = {4: "44,640.92", 6: "43,254.14", 10: "38,998.71"}
    moved = {0: ("0.00", "1,047.78", "45,688.07"), 1: ("0.00", "904.00", "44,784.07"), 2: ("2,260.00", "113.00", "46,931.07"), 3: ("1,130.00", "3,420.15", "44,640.92"), 5: ("0.00", "1,386.78", "43,254.14"),
             7: ("0.00", "3,264.15", "39,989.99"), 8: ("56.50", "0.00", "40,046.49"), 9: ("0.00", "1,047.78", "38,998.71"), 11: ("0.00", "3,264.15", "35,734.56"), 12: ("56.50", "0.00", "35,791.06")}
    assert rows(x, 1) == [["S", "Cash and bank today", "", "", "46,735.85"], *weeks("2026-07-10", *(moved.get(n) or ("0.00", "0.00", calm[n]) for n in range(13)))]
    assert [r[1:] for r in rows(x, 2) if r[0] == ""] == page(f"""
2026-07-15 | Payroll deductions |                                  |          | 1,047.78 | Known
2026-07-17 | Bill               | Pine Properties PP-12            |          |   904.00 | Overdue
2026-07-24 | Invoice            | Maple Synthetic {late["number"]} | 2,260.00 |          | Overdue
2026-07-24 | Credit card        | Corporate card                   |          |   113.00 | Estimate
2026-07-31 | GST/HST            |                                  |          |   156.00 | Known
2026-07-31 | Wages              |                                  |          | 3,264.15 | Estimate
2026-08-01 | Invoice            | Birch Synthetic {soon["number"]} | 1,130.00 |          | Known
2026-08-15 | Bill               | Oak Office Supplies OO-2         |          |   339.00 | Known
2026-08-17 | Payroll deductions |                                  |          | 1,047.78 | Estimate
2026-08-31 | Wages              |                                  |          | 3,264.15 | Estimate
2026-09-04 | Recurring invoice  | Birch Synthetic                  |    56.50 |          | Estimate
2026-09-15 | Payroll deductions |                                  |          | 1,047.78 | Estimate
2026-09-30 | Wages              |                                  |          | 3,264.15 | Estimate
2026-10-05 | Recurring invoice  | Birch Synthetic                  |    56.50 |          | Estimate
""")
    assert lead(x) == ("Lowest balance of the next 90 days", "35,734.56", "2026-09-25 to 2026-10-01")
    # the balance of a week opens the newest week that moved it; every item leads to its entry or to the page that explains it
    assert [r["l"][3]["h"] for r in x["sheets"][1]["rows"][1:]] == ["w0", "w1", "w2", "w3", "w3", "w5", "w5", "w7", "w8", "w9", "w9", "w11", "w12"]
    links = [next(z for z in r["l"] if z) for r in x["sheets"][2]["rows"] if "m" not in r]
    assert [z.get("kind") or ("a" in z and "CARD") or "ENTRY" for z in links] == ["REMITTANCE", "ENTRY", "ENTRY", "CARD", "HST", "WAGES", "ENTRY", "ENTRY", "REMITTANCE", "WAGES", "PLAN", "REMITTANCE", "WAGES", "PLAN"]
    assert links[4]["ref"] == "2026-06-30" and opened(w, x, **Y2026) > 60


# ---------------------------------------------------------------- 4. entries that deserve a second look (R-272)
def number(w, day, amount):
    """The number of the entry with this day and amount; there is only one."""
    (no_, ), = w["inst"].sql("SELECT entry_no FROM tfai_entry WHERE company_id = %s AND entry_date = %s AND total_minor = %s", [w["bk"].cid, day, round(float(amount) * 100)])
    return no_


# 17.29
def test_a_double_payment_a_journal_on_a_sunday_and_a_balance_on_the_wrong_side(irp):
    at(irp["inst"], END)
    w = firm(irp, "IRG")
    rail = add(w, "SUPPLIER", "Synthetic Rail")["id"]
    into(w, "2026-01-05", "20000.50", part(w, "Common shares"), what="Shares paid in")
    for day, amount in (("2026-09-03", "250.00"), ("2026-09-10", "250.00"), ("2026-09-21", "250.00"), ("2026-09-28", "77.00"), ("2026-10-06", "77.00"), ("2026-10-20", "45.00")):
        spend(w, day, amount, "Travel", "Train", party=rail)  # seven days, then eleven days; eight days over the end of a quarter; an ordinary one
    pine = add(w, "SUPPLIER", "Pine Properties")
    b = owed(w, pine, "226.00", "2026-09-01")
    for day in ("2026-09-14", "2026-09-18"):
        settle(w, "PAYMENT", {"customer": pine["id"], "day": day, "account": money(w), "amount": "113.00", "shares": given((b, "113.00"))}, side="EXPENSE")
    office, owner = acc(w, "Office"), acc(w, "Company owes the owner")
    journal(w, "2026-10-04", "12.00", office, owner)  # a Sunday
    journal(w, "2026-10-05", "30.00", office, acc(w, "Inventory"))  # a Monday; more goes out of the inventory than there is
    journal(w, "2026-10-07", "20.00", acc(w, "Income received in advance"), acc(w, "Sales and services"))
    journal(w, "2026-11-07", "1000.00", acc(w, "Rent"), owner)  # a Saturday, and a full thousand
    for day, amount in (("2026-11-03", "3000.00"), ("2026-11-04", "1000.50"), ("2026-11-05", "900.00")):
        spend(w, day, amount, "Rent", "Rent of the hall")
    confirm(w, bank(w, "2026-08-01", "2026-08-31", [("2026-08-04", "RENT OF THE HALL AUGUST", "-2000.00")], "9000.00"))
    use(w, "RENT OF THE HALL AUGUST", part(w, "Rent"))

    want = [(WEEKEND, "2026-11-07", "1000.00", None, ""), (ROUND, "2026-11-07", "1000.00", None, ""), (ROUND, "2026-11-03", "3000.00", None, ""), (DOUBLE, "2026-10-06", "77.00", ("2026-09-28", "77.00"), "Synthetic Rail"),
            (WEEKEND, "2026-10-04", "12.00", None, ""), (DOUBLE, "2026-09-18", "113.00", ("2026-09-14", "113.00"), "Pine Properties"), (DOUBLE, "2026-09-10", "250.00", ("2026-09-03", "250.00"), "Synthetic Rail")]

    def listed(x):
        return [[rule, day, no_, other, name, amount] for _, rule, day, no_, other, _, name, amount in rows(x)]

    def seen(*these):
        return [[rule, day, str(number(w, day, amount)), str(number(w, *other)) if other else "", name, f"{float(amount):,.2f}"] for rule, day, amount, other, name in these]

    x = pack(w, "ODD")
    assert titles(x) == ["Rule", "Day", "Number", "Other entry", "Description", "Name", "Amount"] and listed(x) == seen(*want)
    assert rows(x, 1) == page(f"  | {SIDE} | 1120 | Inventory | -30.00\n  | {SIDE} | 2770 | Income received in advance | -20.00")
    assert (x["counts"], lead(x)) == ([7, 9], ("Entries and accounts to look at", "9", None)) and opened(w, x, **Y2026) == 7 * 2 + 3 + 2
    # a quarter finds its partner in the days before it; the later of two entries counts
    x = pack(w, "ODD", span="Q4")
    assert listed(x) == seen(*want[:5]) and x["counts"] == [5, 7]
    x = pack(w, "ODD", span="M09")
    assert listed(x) == seen(*want[5:]) and x["counts"] == [2, 2]


# ---------------------------------------------------------------- 5. the account of the owners (R-272)
def test_the_account_of_the_owners_and_the_days_to_repay(irp):
    at(irp["inst"], END)
    w = firm(irp, "IRH")
    owes, owed_to = "Owner owes the company", "Company owes the owner"
    into(w, "2026-01-05", "9000.50", part(w, "Common shares"), what="Shares paid in")
    spend(w, "2026-03-02", "2500.00", owes, "Advance to the owner")
    into(w, "2026-06-01", "1000.00", part(w, owes), what="Paid back")
    spend(w, "2026-09-01", "300.00", owes, "Second advance")
    journal(w, "2026-09-02", "45.00", acc(w, "Office"), acc(w, owed_to), "Paper the owner paid for")
    x = pack(w, "OWNER")
    assert [s["name"] for s in x["sheets"]] == ["Accounts of the owners", "Movements"] and lead(x) == ("The owners owe the company", "1,755.00", None)
    assert [[r[1], r[2], *r[4:]] for r in rows(x)] == page("""
1300 | Owner owes the company | 2,800.00 | 1,000.00 | 1,800.00 | 1,800.00
2780 | Company owes the owner |          |    45.00 |    45.00 |    45.00
""")
    assert [[r[1], *r[3:]] for r in rows(x, 1)] == page(f"""
2026-03-02 | {owes}    | Advance to the owner     | | 2,500.00 |          | 2,500.00
2026-06-01 | {owes}    | Paid back                | |          | 1,000.00 | 1,500.00
2026-09-01 | {owes}    | Second advance           | |   300.00 |          | 1,800.00
2026-09-02 | {owed_to} | Paper the owner paid for | |          |    45.00 |    45.00
""")
    missing = "A person owes the company. The days to repay are shown when the shareholder stands in the registers with this account."
    assert missing in x["notes"] and any("subsection 15(2.6)" in n for n in x["notes"]) and opened(w, x, **Y2026) >= 12
    put(w, "SHAREHOLDER", name="Robin Birch", relation="SHAREHOLDER", account=owes)
    x = pack(w, "OWNER")
    assert missing not in x["notes"] and x["sheets"][2]["name"] == "Open advances"
    assert rows(x, 2) == page("  | Robin Birch | 2026-03-02 | 2,500.00 | 1,500.00 | 2027-12-31\n  | Robin Birch | 2026-09-01 | 300.00 | 300.00 | 2027-12-31")


# ---------------------------------------------------------------- 6. the sentences (R-272, F-521)
def numbers(w, name, *sentences, span="YEAR"):
    """The first number of each sentence that is in no figure of the part; None: every number is there."""
    return w["inst"].sql("""SELECT jsonb_agg(tfai_pack_number(x.c, b.b, z.s) ORDER BY z.n) FROM tfai_pack_ask(%s, %s::jsonb) x CROSS JOIN LATERAL (SELECT tfai_pack_build(%s, x.c, %s) AS b OFFSET 0) b
                              CROSS JOIN unnest(%s::text[]) WITH ORDINALITY z (s, n)""", [w["bk"].cid, json.dumps({"fiscal_year": 2026, "span": span}), w["bk"].cid, name, list(sentences)])[0][0]


RIGHT = {
    "YEAR": ("Income was 3,600.00 and costs were 1,362.00.", "The profit before income tax is $2,238.", "Cash and bank stood at 11,103 dollars at the end of December 2026.", "On 31 December 2026 the company held 11,102.50.",
             "On December 31st, 2026 the company held 11102.50.", "On December 31 about 489 dollars have to be set aside for taxes.", "The year 2026 was the first one in these books; on 2025-12-31 there was no money.",
             "2026 年的收入为 3,600.00，净利 2,238.00。", "12 月 31 日的现金为 11,102.50。", "2026 年 12 月 31 日的现金为 11,102.50。", "应预留的税款为 489.25，一般按季度支付。", "The T2 and the T5 slips are made by the CPA."),
    "MONTHS": ("May 2026 was the best month with a profit of 2,000.00.", "In May the income was 2,000.", "2026-09 shows a credit note of 100.00.", "Over the 12 months the costs were 1,362.", "五月的利润最高，为 2,000.00。", "5 月的利润为 2,000.00。"),
    "COSTS": ("Rent is 58.7% of all costs.", "Rent is 59 percent of all costs, Office 22 per cent.", "房租占成本的百分之 58.7。", "房租占成本的 59%。"),
    "CUSTOMERS": ("Birch Synthetic brought 55.6% of the income.", "There were 4 customers.", "The second quarter is not shown apart.", "第二季度没有单独列出。"),
    "CASH": ("The lowest balance of the next 90 days is 9,841.00 in the week from 2027-01-07.", "Over 13 weeks the bill PP-11 of 904.00 and the invoice to Birch Synthetic of 1,030.00 are the largest items.", "At the end of June the company held 10,909.00.")}
WRONG = {
    "YEAR": {"Income was 3,601.00.": "3,601.00", "Income was 3,600.01.": "3,600.01", "Income grew by 12%.": "12%", "Income grew by 12 percent.": "12 percent", "Income doubled.": "doubled", "The profit was about half of the income.": "half",
             "Costs were a third of the income.": "a third", "A quarter of the income was lost.": "a quarter of", "The profit reached two thousand.": "two", "In March 2025 nothing was sold.": "march 2025", "On 2026-02-30 nothing was sold.": "2026-02-30",
             "On 15 March 2026 nothing was sold.": "15 march 2026", "On March 15 nothing was sold.": "march 15", "Income was 3.6k.": "3.6k", "There are 8 figures.": "8", "Travel cost 50.00.": "50.00", "The year 2024 was better.": "2024",
             "利润约为收入的一半。": "一半", "收入为三千六百元。": "三千六百", "收入增加了百分之五十。": "百分之五十", "2025 年 3 月没有收入。": "2025 年 3 月", "3 月 15 日没有收入。": "3 月 15 日"},
    "MONTHS": {"13 月没有收入。": "13 月", "In May the profit was 2,001.": "2,001"},
    "COSTS": {"Rent is 58% of all costs.": "58%", "Rent is 58.8% of all costs.": "58.8%", "房租占成本的百分之 60。": "60%", "Travel was 50.00 and rent 801.00.": "801.00"},
    "CUSTOMERS": {"There were four customers.": "four", "There were 5 customers.": "5"}}


# 17.27: the program looks up every number, in English and in Chinese
def test_a_sentence_holds_only_numbers_that_stand_in_its_part(ira):
    for name, says in RIGHT.items():
        assert dict(zip(says, numbers(ira, name, *says), strict=True)) == dict.fromkeys(says)
    for name, says in WRONG.items():
        assert dict(zip(says, numbers(ira, name, *says), strict=True)) == says
    # the name of a quarter is no number in the report of this quarter, and is one in every other
    assert numbers(ira, "YEAR", "Q2 was good.", "Q3 was good.", span="Q2") == [None, "3"] and numbers(ira, "YEAR", "Q2 was good.") == ["2"]


def small(irp, name):
    """Income 1,000.00, costs 400.00, profit 600.00, 5,600.50 in the bank; 70.18 to set aside."""
    at(irp["inst"], END)
    w = firm(irp, name)
    into(w, "2026-01-05", "5000.50", part(w, "Common shares"), what="Shares paid in")
    into(w, "2026-02-10", "1000.00", part(w, "Sales and services", tax="0"), what="Sold at the market")
    spend(w, "2026-03-10", "100.00", "Office", "Paper")
    spend(w, "2026-04-10", "300.00", "Rent", "Rent of April")
    return w


def by_ai(w, action, name, version, *sentences):
    return w["inst"].call(w["bk"].owner, TEXT, company_id=w["bk"].cid, action=action, fiscal_year=2026, part=name, version_no=version, **({"sentences": list(sentences)} if sentences else {}))


def by_hand(w, action, name, version, *sentences, **p):
    return call(w, TEXT, action=action, fiscal_year=2026, part=name, version_no=version, **({"sentences": list(sentences)} if sentences else {}), **p)


def now(w, name):
    """The text of a part as its page shows it: version, state, by whom, how many were refused, the sentences; and the state that stands beside the part in the list."""
    r = answer(w, part=name)
    t = r["report"]["text"]
    return (t["version_no"], t.get("state"), t.get("origin"), t.get("refused"), [s["says"] for s in t["sentences"]]), next(p.get("text") for p in r["parts"] if p["part"] == name)


GOOD, SECOND = "The profit before income tax is 600.00.", "Costs were 400.00 on an income of 1,000.00."


# 17.27
def test_what_the_ai_got_wrong_is_left_out_and_a_person_releases_the_rest(irp):
    w = small(irp, "IRI")
    r = by_ai(w, "WRITE", "YEAR", 0, GOOD, "Income grew by 12%.", SECOND)
    assert (r["outcome"], r["action"], r["part"], r["text"]["refused"]) == ("RECORDED", "WRITE", "YEAR", 1)
    assert now(w, "YEAR") == ((1, "DRAFT", "AI", 1, [GOOD, SECOND]), "DRAFT")
    assert by_ai(w, "WRITE", "YEAR", 1, GOOD, "Income grew by 12%.", SECOND)["outcome"] == "UNCHANGED" and now(w, "YEAR")[0][0] == 1
    # only wrong ones: the part stands without a text and says so
    assert by_ai(w, "WRITE", "COSTS", 0, "Costs doubled.", "Rent is 3/4 of the costs.")["outcome"] == "RECORDED" and now(w, "COSTS") == ((1, "DRAFT", "AI", 2, []), "DRAFT")
    assert faults(by_hand(w, "RELEASE", "COSTS", 1)) == {"sentences_1": "Write at least one sentence."}
    # an AI releases, changes and withdraws nothing
    for action in ("CHANGE", "RELEASE", "WITHDRAW"):
        assert by_ai(w, action, "YEAR", 1, GOOD)["code"] == "E-USER-ACTION-REQUIRED"
    # released as it was written it stays marked as written by the AI
    r = by_hand(w, "RELEASE", "YEAR", 1)
    assert (r["outcome"], now(w, "YEAR")) == ("RECORDED", ((2, "RELEASED", "AI", None, [GOOD, SECOND]), "RELEASED"))
    assert r["text"]["by"] and r["text"]["at"].startswith("2026-12-31") and by_hand(w, "RELEASE", "YEAR", 2)["outcome"] == "UNCHANGED"
    a = by_ai(w, "WRITE", "YEAR", 2, SECOND)
    assert (a["code"], a["version_no"], a["state"]) == ("E-STATE-TRANSITION", 2, "RELEASED")
    a = by_hand(w, "CHANGE", "YEAR", 1, GOOD)  # somebody else was faster
    assert (a["code"], a["version_no"]) == ("E-STATE-TRANSITION", 2)
    # a person changes it: a draft again, by a person; withdrawn it can be written anew
    assert by_hand(w, "CHANGE", "YEAR", 2, GOOD)["outcome"] == "RECORDED" and now(w, "YEAR") == ((3, "DRAFT", "PERSON", None, [GOOD]), "DRAFT")
    assert by_hand(w, "RELEASE", "YEAR", 3, GOOD, "In 2026 there was one customer.")["outcome"] == "RECORDED" and now(w, "YEAR")[0][:3] == (4, "RELEASED", "PERSON")
    assert by_hand(w, "WITHDRAW", "YEAR", 4)["outcome"] == "RECORDED" and now(w, "YEAR")[1] == "WITHDRAWN"
    for name, version, state in (("YEAR", 5, "WITHDRAWN"), ("CASH", 0, "NEW")):
        a = by_hand(w, "WITHDRAW", name, version)
        assert (a["code"], a["version_no"], a["state"]) == ("E-STATE-TRANSITION", version, state)
    assert by_ai(w, "WRITE", "YEAR", 5, SECOND)["text"]["version_no"] == 6
    seen = w["inst"].sql("SELECT action, detail ->> 'version_no', detail ->> 'sentences', detail ->> 'refused' FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'INTERNAL_REPORT_%%' AND subject_ref LIKE '%%:YEAR:YEAR' ORDER BY (detail ->> 'version_no')::int", [w["bk"].cid])
    assert seen == [("INTERNAL_REPORT_WRITE", "1", "2", "1"), ("INTERNAL_REPORT_RELEASE", "2", "2", "0"), ("INTERNAL_REPORT_CHANGE", "3", "1", "0"), ("INTERNAL_REPORT_RELEASE", "4", "2", "0"), ("INTERNAL_REPORT_WITHDRAW", "5", "2", "0"),
                    ("INTERNAL_REPORT_WRITE", "6", "1", "0")]


# F-521
def test_a_person_reads_what_is_wrong_with_a_sentence(irp):
    w = small(irp, "IRJ")
    good = ["Income was 1,000.00.", "Costs were 400.00.", GOOD, SECOND, "The bank holds 5,600.50."]
    long = "Income was 1,000.00. " + "a" * 280  # 301 characters
    assert faults(by_hand(w, "WRITE", "YEAR", 0, *good, "About 70 dollars are for taxes.")) == {"sentences_6": "At most five sentences."}
    assert faults(by_hand(w, "WRITE", "YEAR", 0, GOOD, long, "The number 046 454 286 is private.", "", "Income grew by 12%.")) == {
        "sentences_2": "At most 300 characters; 301 were typed.", "sentences_3": "A social insurance number does not belong here.", "sentences_5": "The number 12% is in no figure of this part."}
    assert faults(by_hand(w, "WRITE", "YEAR", 0, "", "  ")) == {"sentences_1": "Write at least one sentence."}
    assert by_hand(w, "WRITE", "YEAR", 0, long[:300])["outcome"] == "RECORDED"
    for p in ({}, {"sentences": "Income was 1,000.00."}, {"sentences": [1]}, {"sentences": [GOOD] * 21}):
        assert no(by_hand(w, "WRITE", "MONTHS", 0, **p)) == ("E-INPUT", "sentences")
    assert no(by_hand(w, "PUBLISH", "YEAR", 1, GOOD)) == ("E-INPUT", "action") and no(by_hand(w, "WRITE", "ALL", 0, GOOD)) == ("E-INPUT", "part")
    assert no(call(w, TEXT, action="WRITE", fiscal_year=2026, part="MONTHS", sentences=[GOOD])) == ("E-INPUT", "version_no")
    assert answer(w, part="MONTHS")["report"]["text"] == {"version_no": 0, "sentences": []}


# 17.27: the figures move on and the text stays: the page says so, and the sentence is not released again
def test_a_new_entry_makes_an_old_sentence_wrong(irp):
    w = small(irp, "IRK")
    assert by_hand(w, "RELEASE", "YEAR", 0, GOOD, "Income was 1,000.00.")["text"].get("stale") is None
    spend(w, "2026-05-10", "50.00", "Office", "More paper")
    t = pack(w)["text"]
    assert t["stale"] is True and t["sentences"] == [{"says": GOOD, "fault": "The number 600.00 is in no figure of this part."}, {"says": "Income was 1,000.00."}]
    assert faults(by_hand(w, "RELEASE", "YEAR", 1)) == {"sentences_1": "The number 600.00 is in no figure of this part."}
    # the file leaves the wrong sentence out
    assert comments(made_file(w)[1]) == [["The year on one page", "Income was 1,000.00.", "A person"]]


# ---------------------------------------------------------------- 7. the file (R-272)
def made_file(w, **p):
    r = web(w, MAKE, **{"fiscal_year": 2026, **p})
    return r, w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND id = %s", [w["bk"].cid, r["output_id"]])[0][0]


def comments(spec):
    return next((s["rows"] for s in spec["sheets"] if s["name"] == "Comments"), None)


def test_the_file_holds_the_nine_parts_and_the_released_sentences(irp):
    w = small(irp, "IRL")
    by_ai(w, "WRITE", "YEAR", 0, GOOD)
    r, spec = made_file(w)
    assert (r["report"], r["version"], r["state"], r["unchanged"], r.get("out_of_date", False)) == ("INTERNAL_REPORTS", 1, "REQUESTED", False, False)
    assert (spec["title"], spec["layout"], spec["head"]) == ("Internal reports", "REPORT", [["Company", "CO-IRL Synthetic"], ["Period", "2026-01-01 to 2026-12-31"], ["Made on", "2026-12-31"]])
    # no empty tables: nothing is open, no owner, no item in the next weeks but the tax; a draft is not in the file
    names = [s["name"] for s in spec["sheets"]]
    assert names[:6] == ["The year on one page", "Months", "Costs", "Customers", "Cash by month", "Next 90 days by week"] and "Movements" not in names and comments(spec) is None
    assert "The owner's account: there is nothing to show." in spec["notes"] and "Costs: Income tax is not among these costs." in spec["notes"] and all(c["ok"] for c in spec["checks"])
    assert spec["sheets"][0]["rows"][0][:2] == ["Income", 100000] and [t["figure"] for t in spec["trace"]] == list(PARTS.values())
    again = made_file(w)[0]
    assert (again["unchanged"], again["output_id"]) == (True, r["output_id"]) and answer(w)["made"]["output_id"] == r["output_id"]
    # a released text belongs to it
    by_hand(w, "RELEASE", "YEAR", 1)
    r, spec = made_file(w)
    assert (r["unchanged"], comments(spec)) == (False, [["The year on one page", GOOD, "AI"]])
    q = made_file(w, span="Q1")[0]  # a quarter has versions of its own
    assert (q["output_id"] != r["output_id"], q["version"]) == (True, 1) and "2026-01-01 to 2026-03-31" in q["name"] and "made" not in answer(w, span="Q2")
    spend(w, "2026-05-10", "50.00", "Office", "More paper")
    assert made_file(w)[0]["unchanged"] is False


# ---------------------------------------------------------------- 8. who may do what (R-276)
def test_the_user_of_a_cpa_sees_nothing_here_before_the_release_and_an_ai_only_writes(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "irw")
    inst = w["inst"]
    for k in ("K1", "K2"):
        year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w[k]])[0][0]
        inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w[k], me(w, "ada")["id"], year])
    a = by(w, "uma", GET, "K1", fiscal_year=2026)
    assert a["held"] is True and not {"report", "parts", "made"} & set(a)
    text_ = {"fiscal_year": 2026, "part": "YEAR", "version_no": 0, "sentences": ["There was no income in 2026."]}
    assert by(w, "uma", MAKE, "K1", fiscal_year=2026)["code"] == by(w, "uma", TEXT, "K1", action="RELEASE", **text_)["code"] == by(w, "uma", TEXT, "K1", action="WRITE", **text_)["code"] == "E-AUTH-ROLE"
    assert by(w, "uma", GET, "K2", fiscal_year=2026)["code"] == "E-NOT-FOUND"
    assert ai(w, "ada", TEXT, "K1", action="RELEASE", **text_)["code"] == "E-USER-ACTION-REQUIRED"
    assert ai(w, "ada", TEXT, "K1", action="WRITE", **text_)["text"]["origin"] == "AI"
    assert by(w, "ada", TEXT, "K1", action="RELEASE", fiscal_year=2026, part="YEAR", version_no=1)["text"]["state"] == "RELEASED"
    assert ai(w, "ada", MAKE, "K1", fiscal_year=2026)["state"] == "REQUESTED" and by(w, "ada", GET, "K1", fiscal_year=2026)["made"]["released"] is not True
    assert ai(w, "ada", GET, "K1", fiscal_year=2026)["report"]["text"]["state"] == "RELEASED"
