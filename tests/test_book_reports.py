# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the reports of the own books (banking 0068: report_run.sql, report_book.sql, report_act.sql; R-182, R-183, R-198, R-270 and
R-271; criteria 16.12, 17.1 to 17.3, 17.7, 17.11 and 17.17 to 17.26; field rule F-512): an invented year whose figures are worked out here by hand, by invoice and
by payment; every figure of every report opened down to its entries; a cent that must not be left; the GST/HST draft line by line; the days of the aged lists;
a comparison with a tag; a check that fails; the files; a year that is kept in Wave; what a wrong field says; who may do what. The two reports of wages
have their tests in tests/test_pay_reports.py, the page in worker/test/report.test.mjs. Every name, number and amount is made up."""
import json
import uuid
from datetime import date, datetime, timedelta, timezone
from itertools import pairwise

import pytest

from .platform_world import platform
from .test_bill_papers import acc, booked, firm
from .test_change_over import CHART, CLOSED, balances, sides
from .test_change_over import firm as outside
from .test_ledger_book import cr, dr, post
from .test_rights import ai, by, me
from .test_sale_papers import act, customer, invoice, leave, row
from .test_settle_papers import OFF, company, given, money, settle
from .test_trade_records import add, call, faults
from .test_transactions import enter, out, part
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp15_registers import made

END = datetime(2026, 12, 31, 15, tzinfo=timezone.utc)  # the last day of the year, in the morning
ALL = ("PROFIT_LOSS", "BALANCE_SHEET", "CASH_FLOW", "SALES_TAX", "TAX_LINES", "INCOME_BY_CUSTOMER", "AR_AGING", "CUSTOMER_CREDITS", "PURCHASES_BY_VENDOR", "AP_AGING", "ACCOUNT_BALANCES",
       "TRIAL_BALANCE", "GL_DETAIL")
BOTH = ("INVOICE", "PAYMENT")


@pytest.fixture(scope="module")
def rep(tmp_path_factory, bootstrapped):
    """The installation of these tests. Its clock stands still on the last day of the year 2026; every test has a company of its own."""
    w = made(tmp_path_factory, "rep", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], END)
    return w


@pytest.fixture(scope="module")
def yr(rep):
    """The invented year. Both ways of counting read the same entries; nothing in it is changed by a test."""
    return invented(rep, "RPY")


def invented(rep, name):
    """A company with the invented year; the internal reports (tests/test_internal_reports.py) read the same one."""
    w = firm(rep, name)
    maple, birch, cedar, dogwood = (customer(w, f"{n} Synthetic") for n in ("Maple", "Birch", "Cedar", "Dogwood"))
    enter(w, "IN", {**out(w, "2026-01-05", "1000.00", part(w, "Common shares")), "what": "Shares paid in by the owner"})
    enter(w, "IN", {**out(w, "2026-01-10", "10000.00", part(w, "Long-term loans")), "what": "Loan of the bank"})
    enter(w, "OUT", out(w, "2026-02-02", "2000.00", part(w, "Computers", **{"class": "50"}, in_service="2026-02-02", name="Laptop of the shop"), what="Laptop of the shop"))
    a = leave(w, invoice(w, maple, row("Design", "1000.00"), date="2026-03-10"))
    booked(w, "Oak Office Supplies", "339.00", "2026-03-20", "OO-1", net="300.00", tax="39.00")
    pays(w, maple, a, "2026-04-15", "1130.00")
    oak = next(b for b in web(w, "bill_list")["rows"] if b["number"] == "OO-1")
    settle(w, "PAYMENT", {"customer": web(w, "bill_list", id=oak["id"])["record"]["customer_id"], "day": "2026-04-20", "account": money(w), "amount": "339.00", "shares": given((oak, "339.00"))}, side="EXPENSE")
    b = leave(w, invoice(w, birch, row("Design", "2000.00"), date="2026-05-20", due="2026-06-19"))
    c = leave(w, invoice(w, cedar, row("Advice", "200.00"), date="2026-06-01"))
    pays(w, birch, b, "2026-06-20", "1130.00")
    enter(w, "OUT", out(w, "2026-06-30", "12.00", part(w, "Bank fees and interest"), what="Fees of the account"))
    rail = add(w, "SUPPLIER", "Synthetic Rail")["id"]
    enter(w, "OUT", {**out(w, "2026-07-07", "56.50", part(w, "Travel", tax="13"), party=rail, what="Train to a customer"), "account": money(w, "Corporate card")})
    enter(w, "MOVE", {"day": "2026-07-31", "account": money(w), "to": money(w, "Corporate card"), "amount": "56.50"})
    d = leave(w, invoice(w, dogwood, row("Parts", "500.00", taxes=["GST_ZERO"]), date="2026-08-05"))
    pays(w, dogwood, d, "2026-08-20", "500.00")
    n = act(w, a, "CREDIT", reason="A part came back", amount="113.00", day="2026-09-10")["record"]
    settle(w, "PAYMENT", {"customer": birch["id"], "day": "2026-10-01", "account": money(w), "amount": "300.00", "shares": [], "deposit": "YES"})
    booked(w, "Pine Properties", "904.00", "2026-11-15", "PP-11", "Rent", net="800.00", tax="104.00", due_date="2026-12-15", lines=[("Rent of the office", "800.00")])
    settle(w, "REFUND", {"customer": maple["id"], "credit_note": n["id"], "day": "2026-11-25", "account": money(w), "amount": "50.00", "method": "ETRANSFER"})
    settle(w, "CREDIT_USE", {"customer": birch["id"], "day": "2026-12-01", "currency": "CAD", "shares": given((b, "100.00"))})
    settle(w, "WRITE_OFF", {"invoice": c["id"], "day": "2026-12-15", **OFF}, seen="CAD 226.00")
    enter(w, "OUT", out(w, "2026-12-20", "500.00", part(w, "Dividends"), what="Dividend of the year"))
    w["birch"] = b["number"]
    return w


# ---- reading a report
def pays(w, c, r, day, amount):
    return settle(w, "PAYMENT", {"customer": c["id"], "day": day, "account": money(w), "amount": amount, "shares": given((r, amount))})


def ask(w, report, **p):
    r = web(w, "book_report", **{"report": report, **p})
    assert r["faults"] == [], r["faults"]
    return r


def table(w, report, **p):
    return ask(w, report, **p)["table"]


def text(v, kind):
    return "" if v is None else f"{v / 100:,.2f}" if kind == "MONEY" else str(v)


def rows(t, sheet=0):
    """The rows as a person reads them: the mark (H heading, S sum, T total), then the cells."""
    s = t["sheets"][sheet]
    return [[r.get("m") or "", *(text(v, c["type"]) for v, c in zip(r["c"], s["columns"], strict=True))] for r in s["rows"]]


def page(says):
    return [[c.strip() for c in line.split("|")] for line in says.strip().splitlines()]


def titles(t, sheet=0):
    return [c["title"] for c in t["sheets"][sheet]["columns"]]


def check(t):
    """The checks of a report: what it says, whether it holds, and both amounts."""
    return [(c["says"], c["ok"], c["one"], text(c["a"], "MONEY"), c["other"], text(c["b"], "MONEY")) for c in t["checks"]]


def press(w, report, r, c, **p):
    """What the page asks for when the figure of this row and this column is pressed."""
    when = "THEN" if c.get("then") else "CHANGE" if c.get("diff") else "NOW"
    return web(w, "book_report", report=report, line=r["k"], col=r.get("at") or c["col"], when=when, **p)["figure"]


def figures(t):
    """Every figure of a report that can be pressed: (row, column, amount)."""
    for s in t["sheets"]:
        for r in s["rows"]:
            for c, v in zip(s["columns"], r["c"], strict=True):
                if r.get("k") and c.get("col") and not c.get("pct") and isinstance(v, int):
                    yield r, c, v


# ---------------------------------------------------------------- 1. the invented year, by invoice and by payment (R-270)
PROFIT = {"INVOICE": """
H |      | Income                 |          |
  | 8000 | Sales and services     | 3,600.00 | 100.0
S |      | Income                 | 3,600.00 | 100.0
S |      | Cost of sales          |     0.00 | 0.0
S |      | Gross profit           | 3,600.00 | 100.0
H |      | Costs                  |          |
  | 8590 | Bad debts              |   200.00 | 5.6
  | 8710 | Bank fees and interest |    12.00 | 0.3
  | 8810 | Office                 |   300.00 | 8.3
  | 8910 | Rent                   |   800.00 | 22.2
  | 9200 | Travel                 |    50.00 | 1.4
S |      | Costs                  | 1,362.00 | 37.8
T |      | Profit                 | 2,238.00 | 62.2
""", "PAYMENT": """
H |      | Income                 |          |
  | 8000 | Sales and services     | 2,488.50 | 100.0
S |      | Income                 | 2,488.50 | 100.0
S |      | Cost of sales          |     0.00 | 0.0
S |      | Gross profit           | 2,488.50 | 100.0
H |      | Costs                  |          |
  | 8710 | Bank fees and interest |    12.00 | 0.5
  | 8810 | Office                 |   300.00 | 12.1
  | 9200 | Travel                 |    50.00 | 2.0
S |      | Costs                  |   362.00 | 14.5
T |      | Profit                 | 2,126.50 | 85.5
"""}
SHEET = {"INVOICE": """
H |      | Assets                        |
  | 1002 | Chequing                      | 11,102.50
S |      | Cash and bank                 | 11,102.50
  | 1060 | Customers owe us              |  1,030.00
S |      | Other current assets          |  1,030.00
  | 1774 | Computers                     |  2,000.00
S |      | Long-term assets              |  2,000.00
T |      | Assets                        | 14,132.50
H |      | Liabilities                   |
  | 2620 | We owe suppliers              |    904.00
  | 2680 | HST                           |    227.50
  | 2961 | Customer deposits and credits |    263.00
S |      | Current liabilities           |  1,394.50
  | 3140 | Long-term loans               | 10,000.00
S |      | Long-term liabilities         | 10,000.00
S |      | Liabilities                   | 11,394.50
H |      | Equity                        |
  | 3500 | Common shares                 |  1,000.00
  | 3700 | Dividends                     |   -500.00
  |      | Profit of the year            |  2,238.00
S |      | Equity                        |  2,738.00
T |      | Liabilities and equity        | 14,132.50
""", "PAYMENT": """
H |      | Assets                        |
  | 1002 | Chequing                      | 11,102.50
S |      | Cash and bank                 | 11,102.50
  | 1774 | Computers                     |  2,000.00
S |      | Long-term assets              |  2,000.00
T |      | Assets                        | 13,102.50
H |      | Liabilities                   |
  | 2680 | HST                           |    213.00
  | 2961 | Customer deposits and credits |    263.00
S |      | Current liabilities           |    476.00
  | 3140 | Long-term loans               | 10,000.00
S |      | Long-term liabilities         | 10,000.00
S |      | Liabilities                   | 10,476.00
H |      | Equity                        |
  | 3500 | Common shares                 |  1,000.00
  | 3700 | Dividends                     |   -500.00
  |      | Profit of the year            |  2,126.50
S |      | Equity                        |  2,626.50
T |      | Liabilities and equity        | 13,102.50
"""}
CASH = """
S |      | Cash and bank at the beginning |      0.00
H |      | Operating activities           |
  | 2680 | HST                            |    221.00
  | 2707 | Corporate card                 |    -56.50
  | 2961 | Customer deposits and credits  |    250.00
  | 8000 | Sales and services             |  2,500.00
  | 8710 | Bank fees and interest         |    -12.00
  | 8810 | Office                         |   -300.00
S |      | Operating activities           |  2,602.50
H |      | Investing activities           |
  | 1774 | Computers                      | -2,000.00
S |      | Investing activities           | -2,000.00
H |      | Financing activities           |
  | 3140 | Long-term loans                | 10,000.00
  | 3500 | Common shares                  |  1,000.00
  | 3700 | Dividends                      |   -500.00
S |      | Financing activities           | 10,500.00
S |      | Net change                     | 11,102.50
T |      | Cash and bank at the end       | 11,102.50
"""
TAX = {"INVOICE": """
H | GST/HST                                                       |          |
  | Zero-rated sales                                              |   500.00 |
  | Sales with HST Ontario                                        | 3,100.00 |  403.00
S | Sales                                                         | 3,600.00 |  403.00
  | Purchases                                                     | 1,100.00 | -143.00
  | Bad debts written off                                         |          |  -26.00
S | Net tax                                                       |          |  234.00
  | Purchases without a receipt that is enough for the credit     |    50.00 |   -6.50
S | Owed at the beginning                                         |          |    0.00
T | Owed at the end                                               |          |  227.50
""", "PAYMENT": """
H | GST/HST                                                       |          |
  | Zero-rated sales                                              |   500.00 |
  | Sales with HST Ontario                                        | 1,988.50 |  258.50
S | Sales                                                         | 2,488.50 |  258.50
  | Purchases                                                     |   300.00 |  -39.00
S | Net tax                                                       |          |  219.50
  | Purchases without a receipt that is enough for the credit     |    50.00 |   -6.50
S | Owed at the beginning                                         |          |    0.00
T | Owed at the end                                               |          |  213.00
"""}
CUSTOMERS = {"INVOICE": """
  | Birch Synthetic   | 2,000.00 | 1,088.50 |   911.50
  | Cedar Synthetic   |   200.00 |          |   200.00
  | Dogwood Synthetic |   500.00 |   500.00 |     0.00
  | Maple Synthetic   |   900.00 |   900.00 |     0.00
T | Total             | 3,600.00 | 2,488.50 | 1,111.50
""", "PAYMENT": """
  | Birch Synthetic   | 1,088.50
  | Dogwood Synthetic |   500.00
  | Maple Synthetic   |   900.00
T | Total             | 2,488.50
"""}
SUPPLIERS = {"INVOICE": """
  | Oak Office Supplies |   300.00 |       |   300.00 | 300.00 |   0.00
  | Pine Properties     |   800.00 |       |   800.00 |        | 800.00
  | Synthetic Rail      |          | 50.00 |    50.00 |  50.00 |   0.00
  | Without a supplier  |          | 12.00 |    12.00 |  12.00 |   0.00
T | Total               | 1,100.00 | 62.00 | 1,162.00 | 362.00 | 800.00
""", "PAYMENT": """
  | Oak Office Supplies | 300.00 |       | 300.00
  | Synthetic Rail      |        | 50.00 |  50.00
  | Without a supplier  |        | 12.00 |  12.00
T | Total               | 300.00 | 62.00 | 362.00
"""}
CREDITS = """
  | Birch Synthetic |      | 300.00 |        | -100.00 |        | 200.00
  | Maple Synthetic |      |        | 113.00 |         | -50.00 |  63.00
T | Total           | 0.00 | 300.00 | 113.00 | -100.00 | -50.00 | 263.00
"""
AGED = {"AR_AGING": """
S | Birch Synthetic |         |            |            | 0.00 | 0.00 | 0.00 | 0.00 | 1,030.00 | 1,030.00
  | Birch Synthetic | {birch} | 2026-05-20 | 2026-06-19 |      |      |      |      | 1,030.00 | 1,030.00
T | Total           |         |            |            | 0.00 | 0.00 | 0.00 | 0.00 | 1,030.00 | 1,030.00
""", "AP_AGING": """
S | Pine Properties |       |            |            | 0.00 | 904.00 | 0.00 | 0.00 | 0.00 | 904.00
  | Pine Properties | PP-11 | 2026-11-15 | 2026-12-15 |      | 904.00 |      |      |      | 904.00
T | Total           |       |            |            | 0.00 | 904.00 | 0.00 | 0.00 | 0.00 | 904.00
"""}
TRIAL = {"INVOICE": """
  | 1002 | Chequing                      | 11,102.50 |
  | 1060 | Customers owe us              |  1,030.00 |
  | 1774 | Computers                     |  2,000.00 |
  | 2620 | We owe suppliers              |           |    904.00
  | 2680 | HST                           |           |    227.50
  | 2961 | Customer deposits and credits |           |    263.00
  | 3140 | Long-term loans               |           | 10,000.00
  | 3500 | Common shares                 |           |  1,000.00
  | 3700 | Dividends                     |    500.00 |
  | 8000 | Sales and services            |           |  3,600.00
  | 8590 | Bad debts                     |    200.00 |
  | 8710 | Bank fees and interest        |     12.00 |
  | 8810 | Office                        |    300.00 |
  | 8910 | Rent                          |    800.00 |
  | 9200 | Travel                        |     50.00 |
T |      | Total                         | 15,994.50 | 15,994.50
""", "PAYMENT": """
  | 1002 | Chequing                      | 11,102.50 |
  | 1774 | Computers                     |  2,000.00 |
  | 2680 | HST                           |           |    213.00
  | 2961 | Customer deposits and credits |           |    263.00
  | 3140 | Long-term loans               |           | 10,000.00
  | 3500 | Common shares                 |           |  1,000.00
  | 3700 | Dividends                     |    500.00 |
  | 8000 | Sales and services            |           |  2,488.50
  | 8710 | Bank fees and interest        |     12.00 |
  | 8810 | Office                        |    300.00 |
  | 9200 | Travel                        |     50.00 |
T |      | Total                         | 13,964.50 | 13,964.50
"""}
MOVES = {"INVOICE": """
  | 1002 | Chequing                      | | 14,060.00 |  2,957.50 | 11,102.50 | 11,102.50
  | 1060 | Customers owe us              | |  4,116.00 |  3,086.00 |  1,030.00 |  1,030.00
  | 1774 | Computers                     | |  2,000.00 |           |  2,000.00 |  2,000.00
  | 2620 | We owe suppliers              | |    339.00 |  1,243.00 |    904.00 |    904.00
  | 2680 | HST                           | |    188.50 |    416.00 |    227.50 |    227.50
  | 2707 | Corporate card                | |     56.50 |     56.50 |      0.00 |      0.00
  | 2961 | Customer deposits and credits | |    150.00 |    413.00 |    263.00 |    263.00
  | 3140 | Long-term loans               | |           | 10,000.00 | 10,000.00 | 10,000.00
  | 3500 | Common shares                 | |           |  1,000.00 |  1,000.00 |  1,000.00
  | 3700 | Dividends                     | |    500.00 |           |   -500.00 |   -500.00
  | 8000 | Sales and services            | |    100.00 |  3,700.00 |  3,600.00 |  3,600.00
  | 8590 | Bad debts                     | |    200.00 |           |    200.00 |    200.00
  | 8710 | Bank fees and interest        | |     12.00 |           |     12.00 |     12.00
  | 8810 | Office                        | |    300.00 |           |    300.00 |    300.00
  | 8910 | Rent                          | |    800.00 |           |    800.00 |    800.00
  | 9200 | Travel                        | |     50.00 |           |     50.00 |     50.00
T |      | Total                         | | 22,872.00 | 22,872.00 |           |
""", "PAYMENT": """
  | 1002 | Chequing                      | | 14,060.00 |  2,957.50 | 11,102.50 | 11,102.50
  | 1774 | Computers                     | |  2,000.00 |           |  2,000.00 |  2,000.00
  | 2680 | HST                           | |     58.50 |    271.50 |    213.00 |    213.00
  | 2707 | Corporate card                | |     56.50 |     56.50 |      0.00 |      0.00
  | 2961 | Customer deposits and credits | |    150.00 |    413.00 |    263.00 |    263.00
  | 3140 | Long-term loans               | |           | 10,000.00 | 10,000.00 | 10,000.00
  | 3500 | Common shares                 | |           |  1,000.00 |  1,000.00 |  1,000.00
  | 3700 | Dividends                     | |    500.00 |           |   -500.00 |   -500.00
  | 8000 | Sales and services            | |    100.00 |  2,588.50 |  2,488.50 |  2,488.50
  | 8710 | Bank fees and interest        | |     12.00 |           |     12.00 |     12.00
  | 8810 | Office                        | |    300.00 |           |    300.00 |    300.00
  | 9200 | Travel                        | |     50.00 |           |     50.00 |     50.00
T |      | Total                         | | 17,287.00 | 17,287.00 |           |
"""}
EXPECTED = {"PROFIT_LOSS": PROFIT, "BALANCE_SHEET": SHEET, "CASH_FLOW": CASH, "SALES_TAX": TAX, "INCOME_BY_CUSTOMER": CUSTOMERS, "PURCHASES_BY_VENDOR": SUPPLIERS, "CUSTOMER_CREDITS": CREDITS,
            "AR_AGING": AGED["AR_AGING"], "AP_AGING": AGED["AP_AGING"], "TRIAL_BALANCE": TRIAL, "ACCOUNT_BALANCES": MOVES}


# 17.1, 17.2, 17.17
@pytest.mark.parametrize("basis", BOTH)
@pytest.mark.parametrize("report", list(EXPECTED))
def test_the_reports_of_the_invented_year_equal_the_figures_worked_out_by_hand(yr, report, basis):
    e = EXPECTED[report]
    t = table(yr, report, fiscal_year=2026, basis=basis)
    assert rows(t) == page((e if isinstance(e, str) else e[basis]).replace("{birch}", yr["birch"]))
    assert all(c["ok"] for c in t["checks"]) and (t["company"], t["made"], t["basis"], t["to"]) == ("CO-RPY Synthetic", "2026-12-31", basis, "2026-12-31")


# 17.2, 17.11, 17.17: the same accounts under the codes of the schedules
@pytest.mark.parametrize("basis", BOTH)
def test_the_tax_lines_have_the_sums_of_the_schedules(yr, basis):
    t = table(yr, "TAX_LINES", fiscal_year=2026, basis=basis)
    r, paid = rows(t), basis == "PAYMENT"
    assert [x[2:] for x in r if x[0] == "T"] == [["Assets (Schedule 100)", "13,102.50" if paid else "14,132.50"], ["Liabilities (Schedule 100)", "10,476.00" if paid else "11,394.50"],
                                                ["Equity (Schedule 100)", "500.00"], ["Income (Schedule 125)", "2,488.50" if paid else "3,600.00"], ["Costs (Schedule 125)", "362.00" if paid else "1,362.00"]]
    assert [x for x in r if x[1] in ("1060", "2620", "3700", "8590") and x[0] == "S"] == ([["S", "3700", "Code 3700", "-500.00"]] if paid else
           [["S", "1060", "Code 1060", "1,030.00"], ["S", "2620", "Code 2620", "904.00"], ["S", "3700", "Code 3700", "-500.00"], ["S", "8590", "Code 8590", "200.00"]])
    assert "This list is information and not tax advice." in t["notes"]
    if paid:
        assert t["checks"] == [] and "Schedules 100 and 125 count by invoice. This list is not compared with them." in t["notes"]
    else:
        assert [(c[0], c[1], c[3], c[5]) for c in check(t)] == [(f"{a} Schedule {n}.", True, v, v) for a, n, v in (
            ("Assets equal", 100, "14,132.50"), ("Liabilities equal", 100, "11,394.50"), ("Equity equals", 100, "500.00"), ("Income equals", 125, "3,600.00"), ("Costs equal", 125, "1,362.00"), ("Income tax equals", 125, "0.00"))]


# 17.2, 17.17: every entry of an account with the balance after it
def test_the_account_transactions_lead_to_the_balances(yr):
    bank = money(yr)
    t = table(yr, "GL_DETAIL", fiscal_year=2026, accounts=[bank])
    assert [[x[0], x[1], x[6], x[7], x[8]] for x in rows(t)] == page("""
H |            |           |          |      0.00
  | 2026-01-05 |  1,000.00 |          |  1,000.00
  | 2026-01-10 | 10,000.00 |          | 11,000.00
  | 2026-02-02 |           | 2,000.00 |  9,000.00
  | 2026-04-15 |  1,130.00 |          | 10,130.00
  | 2026-04-20 |           |   339.00 |  9,791.00
  | 2026-06-20 |  1,130.00 |          | 10,921.00
  | 2026-06-30 |           |    12.00 | 10,909.00
  | 2026-07-31 |           |    56.50 | 10,852.50
  | 2026-08-20 |    500.00 |          | 11,352.50
  | 2026-10-01 |    300.00 |          | 11,652.50
  | 2026-11-25 |           |    50.00 | 11,602.50
  | 2026-12-20 |           |   500.00 | 11,102.50
S |            | 14,060.00 | 2,957.50 | 11,102.50
""")
    assert (t["accounts"], t["entries"], check(t)) == (["Chequing"], 12, [("The closing balances equal the trial balance.", True, "Accounts that stand on the debit side", "11,102.50", "The same accounts in the trial balance", "11,102.50")])
    for basis in BOTH:  # all accounts: each ends where the account balances end
        whole = [x for x in rows(table(yr, "GL_DETAIL", fiscal_year=2026, basis=basis)) if x[0] == "S"]
        assert [[x[3], x[6], x[7], x[8]] for x in whole] == [[x[2], x[4], x[5], x[7]] for x in page(MOVES[basis]) if x[0] == ""]


# 17.2
def test_the_checks_name_both_amounts(yr):
    of = {r: [c[:1] + c[2:] for c in check(table(yr, r, fiscal_year=2026))] for r in ALL if r not in ("TAX_LINES", "GL_DETAIL")}
    assert of == {
        "PROFIT_LOSS": [("The profit equals the change of the balance sheet.", "Profit", "2,238.00", "Change of assets less debts and equity", "2,238.00")],
        "BALANCE_SHEET": [("Both sides are equal.", "Assets", "14,132.50", "Liabilities and equity", "14,132.50")],
        "CASH_FLOW": [("The closing balance equals the bank and cash accounts.", "Closing balance", "11,102.50", "Bank and cash accounts", "11,102.50")],
        "SALES_TAX": [],  # a whole year is no period of the return here: the quarters are compared
        "INCOME_BY_CUSTOMER": [("The total equals the income in profit and loss.", "Income by customer", "3,600.00", "Income in profit and loss", "3,600.00")],
        "AR_AGING": [("The total equals the balance of the account.", "Aged receivables", "1,030.00", "Customers owe us", "1,030.00")],
        "CUSTOMER_CREDITS": [("The total equals the account for customer deposits and credits.", "Credits of the customers", "263.00", "Customer deposits and credits", "263.00")],
        "PURCHASES_BY_VENDOR": [("The total equals the bills of the period.", "Bills in this report", "1,100.00", "Bills of the period", "1,100.00")],
        "AP_AGING": [("The total equals the balance of the account.", "Aged payables", "904.00", "We owe suppliers", "904.00")],
        "ACCOUNT_BALANCES": [("Debits equal credits.", "Debit", "22,872.00", "Credit", "22,872.00")],
        "TRIAL_BALANCE": [("Both sides are equal.", "Debit", "15,994.50", "Credit", "15,994.50")]}
    assert table(yr, "SALES_TAX", fiscal_year=2026)["notes"] == ["A tax with a minus is in favour of the company.", "These days are not a GST/HST period. The report is not compared with the draft."]
    assert "By payment: what customers have not paid and what the company has not paid to suppliers is not in this balance sheet." in table(yr, "BALANCE_SHEET", fiscal_year=2026, basis="PAYMENT")["notes"]


# 17.17: only the totals
def test_the_short_form_keeps_every_total_and_leaves_the_accounts_out(yr):
    for report in ("PROFIT_LOSS", "BALANCE_SHEET", "CASH_FLOW"):
        full, short = rows(table(yr, report, fiscal_year=2026)), rows(table(yr, report, fiscal_year=2026, view="SHORT"))
        assert [x for x in short if x[0] in ("S", "T")] == [x for x in full if x[0] in ("S", "T")] and not [x for x in short if x[1]]
    for report, name in (("AR_AGING", "Birch Synthetic"), ("AP_AGING", "Pine Properties")):
        t = table(yr, report, fiscal_year=2026, view="SHORT")
        assert [x[1] for x in rows(t)] == [name, "Total"] and "Number" not in titles(t)


# ---------------------------------------------------------------- 2. every figure opens its entries, every entry its paper (R-271)
# 17.3, 17.18
@pytest.mark.parametrize("basis", BOTH)
@pytest.mark.parametrize("report", ALL)
def test_every_figure_opens_the_entries_that_add_up_to_it(yr, report, basis):
    p = {"fiscal_year": 2026, "basis": basis, **({"accounts": [money(yr), acc(yr, "HST")]} if report == "GL_DETAIL" else {})}
    pressed, entries = set(), set()
    for r, c, v in figures(table(yr, report, **p)):
        key = (r["k"], r.get("at") or c["col"])
        if key in pressed:
            continue
        pressed.add(key)
        f = press(yr, report, r, c, **p)
        assert (f["figure"], f["sum"], sum(x["amount"] for x in f["rows"]), f["count"], f.get("next")) == (v, v, v, len(f["rows"]), None), (key, f)
        assert all(x["amount"] and x["day"] <= "2026-12-31" for x in f["rows"]), (key, f)
        # a figure of this year has an entry of the books behind it; under one account no entry stands in the list only to be taken away again (a sum of several accounts shows both sides of it)
        by_entry = {}
        for x in f["rows"]:
            by_entry[x["entry_no"]] = by_entry.get(x["entry_no"], 0) + x["amount"]
        assert None not in by_entry and (v == 0 or ":" not in r["k"] or all(by_entry.values())), (key, f)
        entries |= set(by_entry)
    assert len(pressed) >= 4 and entries
    for e in entries:
        a = web(yr, "entry_list", id=str(e))
        r = a["record"]
        assert (r["no"], r["state"], bool(r["by"]), bool(r["says"])) == (e, "POSTED", True, True)
        if r["kind"] == "BILL":  # a bill opens the paper of the supplier
            assert r["paper_source"]["source_id"] in a["originals"]


def test_a_figure_that_is_not_in_the_report_opens_nothing(yr):
    for p in ({"line": "A:" + str(uuid.uuid4()), "col": "v"}, {"line": "INCOME", "col": "debit"}, {"line": "INCOME", "col": "v", "when": "THEN"}):
        r = call(yr, "book_report", report="PROFIT_LOSS", fiscal_year=2026, **p)
        assert (r["ok"], r["code"], r["field"]) == (False, "E-NOT-FOUND", "line")


# ---------------------------------------------------------------- 3. the cases of the criteria
# 17.19
def test_an_invoice_paid_in_three_parts_leaves_no_cent(rep):
    w = firm(rep, "RPI")
    c = customer(w, "Alder Synthetic")
    a = leave(w, invoice(w, c, row("Advice", "100.00"), date="2026-05-01"))
    got = []
    for day, amount in (("2026-05-10", "37.67"), ("2026-06-10", "37.67"), ("2026-07-10", "37.66")):
        pays(w, c, a, day, amount)
        p = {"from": "2026-01-01", "to": day, "basis": "PAYMENT"}
        got.append((rows(table(w, "PROFIT_LOSS", **p))[2][3], rows(table(w, "SALES_TAX", **p))[-1][3]))
    assert got == [("33.34", "4.33"), ("66.68", "8.66"), ("100.00", "13.00")]
    # by invoice the whole sale counts on its own day
    assert rows(table(w, "PROFIT_LOSS", **{"from": "2026-05-01", "to": "2026-05-01"}))[2][3] == "100.00"
    r, col, _ = next(x for x in figures(table(w, "PROFIT_LOSS", fiscal_year=2026, basis="PAYMENT")) if x[0]["k"] == "INCOME")
    assert sorted((x["day"], x["amount"]) for x in press(w, "PROFIT_LOSS", r, col, fiscal_year=2026, basis="PAYMENT")["rows"]) == [("2026-05-10", 3334), ("2026-06-10", 3334), ("2026-07-10", 3332)]


# 17.20
def test_more_hst_paid_than_collected_stands_among_the_assets(rep):
    w = firm(rep, "RPH")
    leave(w, invoice(w, customer(w, "Alder Synthetic"), row("Advice", "1000.00"), date="2026-03-02"))
    booked(w, "Oak Office Supplies", "2868.46", "2026-03-10", "OO-7", net="2538.46", tax="330.00", due_date="2026-04-10", lines=[("Paper and toner", "2538.46")])
    t = table(w, "BALANCE_SHEET", fiscal_year=2026)
    got = {x[2]: (x[0], x[3]) for x in rows(t) if x[3]}
    assert got.get("HST refund due") == ("", "200.00") and "HST" not in got, got
    assert (got["Other current assets"], got["Liabilities"], got["Assets"], got["Liabilities and equity"]) == (("S", "1,330.00"), ("S", "2,868.46"), ("T", "1,330.00"), ("T", "1,330.00"))
    r, c, v = next(x for x in figures(t) if x[0]["c"][1] == "HST refund due")
    assert sorted(x["amount"] for x in press(w, "BALANCE_SHEET", r, c, fiscal_year=2026)["rows"]) == [-13000, 33000] and v == 20000
    assert check(t)[0][1] is True


# 17.21
def test_the_cash_flow_knows_operating_investing_and_financing_and_no_transfer(rep):
    w = firm(rep, "RPF")
    enter(w, "IN", {**out(w, "2026-02-01", "10000.00", part(w, "Long-term loans")), "what": "Loan of the bank"})
    enter(w, "OUT", out(w, "2026-02-10", "2000.00", part(w, "Computers", **{"class": "50"}, in_service="2026-02-10", name="Server"), what="Server of the office"))
    enter(w, "IN", {**out(w, "2026-03-01", "565.00", part(w, "Sales and services", tax="13")), "what": "Sales of the day"})
    enter(w, "OUT", out(w, "2026-03-15", "300.00", part(w, "Dividends"), what="Dividend"))
    enter(w, "MOVE", {"day": "2026-03-20", "account": money(w), "to": money(w, "Cash"), "amount": "100.00"})
    for basis in BOTH:
        t = table(w, "CASH_FLOW", fiscal_year=2026, basis=basis)
        assert rows(t) == page("""
S |      | Cash and bank at the beginning |      0.00
H |      | Operating activities           |
  | 2680 | HST                            |     65.00
  | 8000 | Sales and services             |    500.00
S |      | Operating activities           |    565.00
H |      | Investing activities           |
  | 1774 | Computers                      | -2,000.00
S |      | Investing activities           | -2,000.00
H |      | Financing activities           |
  | 3140 | Long-term loans                | 10,000.00
  | 3700 | Dividends                      |   -300.00
S |      | Financing activities           |  9,700.00
S |      | Net change                     |  8,265.00
T |      | Cash and bank at the end       |  8,265.00
""")
        assert check(t) == [("The closing balance equals the bank and cash accounts.", True, "Closing balance", "8,265.00", "Bank and cash accounts", "8,265.00")]
    # the second quarter begins with what the first one left, and nothing moved in it
    assert [x[3] for x in rows(table(w, "CASH_FLOW", fiscal_year=2026, span="Q2"))] == ["8,265.00", "0.00", "0.00", "0.00", "0.00", "8,265.00"]


# 17.22
def test_the_sales_tax_of_a_quarter_is_the_draft_of_the_return_line_by_line(rep):
    w = firm(rep, "RPT")
    c = customer(w, "Alder Synthetic")
    a = leave(w, invoice(w, c, row("Design", "1000.00"), date="2026-04-10"))
    b = leave(w, invoice(w, customer(w, "Beech Synthetic"), row("Advice", "200.00"), date="2026-04-20"))
    leave(w, invoice(w, c, row("Parts", "400.00", taxes=["GST_ZERO"]), date="2026-05-01"))
    act(w, a, "CREDIT", reason="A part came back", amount="113.00", day="2026-05-15")
    booked(w, "Oak Office Supplies", "339.00", "2026-06-05", "OO-9", net="300.00", tax="39.00")
    settle(w, "WRITE_OFF", {"invoice": b["id"], "day": "2026-06-25", **OFF}, seen="CAD 226.00")
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    g = web(w, "gst_prepare", period_end="2026-06-30")
    t = table(w, "SALES_TAX", fiscal_year=2026, span="Q2")
    assert rows(t) == page("""
H | GST/HST                |          |
  | Zero-rated sales       |   400.00 |
  | Sales with HST Ontario | 1,100.00 | 143.00
S | Sales                  | 1,500.00 | 143.00
  | Purchases              |   300.00 | -39.00
  | Bad debts written off  |          | -26.00
S | Net tax                |          |  78.00
S | Owed at the beginning  |          |   0.00
T | Owed at the end        |          |  78.00
""")
    assert check(t) == [
        ("Sales equal line 101 of the GST/HST draft.", True, "Sales, in whole dollars", "1,500.00", "Line 101", "1,500.00"),
        ("Tax on sales equals line 103 of the GST/HST draft.", True, "Tax on sales", "143.00", "Line 103", "143.00"),
        ("Tax on purchases equals the credits of the GST/HST draft.", True, "Tax on purchases", "39.00", "Credits of the draft", "39.00"),
        ("Tax on bad debts equals the GST/HST draft.", True, "Bad debts", "26.00", "Bad debts of the draft", "26.00")]
    assert (g["lines"]["101"], g["lines"]["103"], g["lines"]["106"], g["lines"]["109"]) == (150000, 14300, 3900, 7800)
    # by payment the report stands by itself: the return counts by invoice
    assert table(w, "SALES_TAX", fiscal_year=2026, span="Q2", basis="PAYMENT")["checks"] == []


# 17.22, money received without an invoice: a sale without GST/HST counts as in the draft, a part that is not marked as a sale does not
def test_a_sale_without_tax_that_was_entered_by_hand_counts_as_in_the_draft(rep):
    w = firm(rep, "RPZ")
    leave(w, invoice(w, customer(w, "Alder Synthetic"), row("Design", "1000.00"), date="2026-04-10"))
    for day, amount, parts in (("2026-05-04", "100.00", [part(w, "Sales and services", tax="0")]),
                               # the same account twice: a sale with its tax, and an amount that is no sale
                               ("2026-05-11", "163.00", [part(w, "Sales and services", "113.00", tax="13"), part(w, "Sales and services", "50.00")]),
                               ("2026-05-18", "20.00", [part(w, "Interest and investment income")]),
                               ("2026-05-25", "173.00", [part(w, "Sales and services", "60.00", tax="0"), part(w, "Sales and services", "113.00", tax="13")]),
                               ("2026-05-26", "7.00", [part(w, "Sales and services")])):
        enter(w, "IN", {**out(w, day, amount, *parts), "what": "Money of the day"})
    g = web(w, "gst_prepare", period_end="2026-06-30")
    t = table(w, "SALES_TAX", fiscal_year=2026, span="Q2")
    assert rows(t) == page("""
H | GST/HST                |          |
  | Sales with HST         |   200.00 |  26.00
  | Sales with HST Ontario | 1,000.00 | 130.00
  | Sales without tax      |   160.00 |
S | Sales                  | 1,360.00 | 156.00
  | Purchases              |          |
S | Net tax                |          | 156.00
S | Owed at the beginning  |          |   0.00
T | Owed at the end        |          | 156.00
""")
    assert check(t)[:2] == [("Sales equal line 101 of the GST/HST draft.", True, "Sales, in whole dollars", "1,360.00", "Line 101", "1,360.00"),
                            ("Tax on sales equals line 103 of the GST/HST draft.", True, "Tax on sales", "156.00", "Line 103", "156.00")]
    assert [c["ok"] for c in t["checks"]] == [True] * 3 and (g["lines"]["101"], g["lines"]["103"]) == (136000, 15600)
    # the figure opens the two entries behind it
    r, col, _ = next(x for x in figures(t) if x[0]["k"] == "NONE")
    assert sorted((x["day"], abs(x["amount"])) for x in press(w, "SALES_TAX", r, col, fiscal_year=2026, span="Q2")["rows"]) == [("2026-05-04", 10000), ("2026-05-25", 6000)]
    # by payment the invoice is still open, and the money received counts on its day
    got = {x[1]: x[2:] for x in rows(table(w, "SALES_TAX", fiscal_year=2026, span="Q2", basis="PAYMENT"))}
    assert (got["Sales with HST"], got["Sales without tax"], got["Sales"]) == (["200.00", "26.00"], ["160.00", ""], ["360.00", "26.00"]) and "Sales with HST Ontario" not in got


# 17.23
def test_the_days_since_an_invoice_was_due_choose_its_column(rep):
    w = firm(rep, "RPD")
    c = customer(w, "Alder Synthetic")
    due = ("2026-06-30", "2026-06-29", "2026-05-31", "2026-05-30", "2026-05-01", "2026-04-30", "2026-04-01", "2026-03-31")
    for n, day in enumerate(due):  # 1, 2, 4 … 128: every sum tells which invoices are in it
        leave(w, invoice(w, c, row("Parts", f"{2 ** n}.00", taxes=["GST_ZERO"]), date="2026-03-01", due=day))
    t = table(w, "AR_AGING", to="2026-06-30")
    r = rows(t)
    assert titles(t)[4:] == ["Not due", "1 to 30 days", "31 to 60 days", "61 to 90 days", "Over 90 days", "Total"]
    assert (len(r), r[0][0], r[-1][0]) == (10, "S", "T")
    assert r[0][5:] == r[-1][5:] == ["1.00", "6.00", "24.00", "96.00", "128.00", "255.00"]
    assert [(x[4], next(i for i, v in enumerate(x[5:10]) if v), x[10]) for x in r[1:-1]] == [(d, b, f"{2 ** n}.00") for n, d, b in sorted(zip(range(8), due, (0, 1, 1, 2, 2, 3, 3, 4), strict=True), key=lambda x: x[1])]
    # one day later each of them has moved on by a day
    assert rows(table(w, "AR_AGING", to="2026-07-01"))[-1][5:] == ["0.00", "3.00", "12.00", "48.00", "192.00", "255.00"]


# 17.24
def test_a_credit_note_lowers_the_income_and_a_deposit_is_no_income(rep):
    w = firm(rep, "RPC")
    alder, beech = customer(w, "Alder Synthetic", taxes=["GST_ZERO"]), customer(w, "Beech Synthetic", taxes=["GST_ZERO"])
    a = leave(w, invoice(w, alder, row("Design", "1000.00"), date="2026-03-02"))
    leave(w, invoice(w, beech, row("Design", "500.00"), date="2026-03-03"))
    pays(w, alder, a, "2026-03-20", "1000.00")
    act(w, a, "CREDIT", reason="A part came back", amount="200.00", day="2026-04-01")
    settle(w, "PAYMENT", {"customer": beech["id"], "day": "2026-04-10", "account": money(w), "amount": "300.00", "shares": [], "deposit": "YES"})
    assert rows(table(w, "INCOME_BY_CUSTOMER", fiscal_year=2026)) == page("""
  | Alder Synthetic |   800.00 | 800.00 |   0.00
  | Beech Synthetic |   500.00 |        | 500.00
T | Total           | 1,300.00 | 800.00 | 500.00
""")
    t = table(w, "CUSTOMER_CREDITS", fiscal_year=2026)
    assert rows(t) == page("""
  | Alder Synthetic |      |        | 200.00 |      |      | 200.00
  | Beech Synthetic |      | 300.00 |        |      |      | 300.00
T | Total           | 0.00 | 300.00 | 200.00 | 0.00 | 0.00 | 500.00
""")
    assert check(t)[0][1:] == (True, "Credits of the customers", "500.00", "Customer deposits and credits", "500.00")
    assert [x[3] for x in rows(table(w, "PROFIT_LOSS", fiscal_year=2026)) if x[0] == "T"] == ["1,300.00"]


# ---------------------------------------------------------------- 4. comparison, tag and the files
def order(w, report, **p):
    r = web(w, "book_report_make", report=report, **p)
    spec = w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND id = %s", [w["bk"].cid, r["output_id"]])[0][0]
    return r, spec


def shop(rep, name):
    """Two quarters of purchases of one supplier, whose name begins like a formula, for a shop and without a tag."""
    w = firm(rep, name)
    who = add(w, "SUPPLIER", "=SUM(A1:A9) Synthetic")["id"]
    for day, amount, tag in (("2026-02-03", "100.00", "Shop"), ("2026-04-07", "250.00", "Shop"), ("2026-05-08", "40.00", None)):
        enter(w, "OUT", out(w, day, amount, part(w, "Office", **({"tag": tag} if tag else {})), party=who, what="Shelves"))
    return w


# 17.1, 17.25
def test_a_comparison_with_a_tag_is_the_same_on_the_page_and_in_the_files(rep):
    w = shop(rep, "RPG")
    p = {"fiscal_year": 2026, "span": "Q2", "compare": "BEFORE", "tag": "Shop"}
    r = ask(w, "PURCHASES_BY_VENDOR", **p)
    t = r["table"]
    assert titles(t) == ["Supplier", "Bills", "Without a bill", "Purchases", "Paid", "Not paid", "2026-01-01 to 2026-03-31", "Net change"]
    assert rows(t) == page("""
  | =SUM(A1:A9) Synthetic |      | 250.00 | 250.00 | 250.00 | 0.00 | 100.00 | 150.00
T | Total                 | 0.00 | 250.00 | 250.00 | 250.00 | 0.00 | 100.00 | 150.00
""")
    got = {c["title"]: press(w, "PURCHASES_BY_VENDOR", x, c, **p) for x, c, _ in figures(t) if x.get("m") == "T" and c["title"] in ("Purchases", "2026-01-01 to 2026-03-31", "Net change")}
    assert {k: (f["sum"], sorted((x["day"], x["amount"]) for x in f["rows"])) for k, f in got.items()} == {
        "Purchases": (25000, [("2026-04-07", 25000)]), "2026-01-01 to 2026-03-31": (10000, [("2026-02-03", 10000)]), "Net change": (15000, [("2026-02-03", -10000), ("2026-04-07", 25000)])}
    o, spec = order(w, "PURCHASES_BY_VENDOR", **p)
    s = spec["sheets"][0]
    assert ([c["title"] for c in s["columns"]], s["rows"], s["marks"]) == (titles(t), [x["c"] for x in t["sheets"][0]["rows"]], ["", "T"])
    assert dict(spec["head"]) == {"Company": "CO-RPG Synthetic", "Period": "2026-04-01 to 2026-06-30", "Basis": "By invoice", "Compared with": "2026-01-01 to 2026-03-31", "Tag": "Shop", "Made on": "2026-12-31"}
    assert (o["state"], o["folder"], spec["layout"], spec["title"]) == ("REQUESTED", "50-Corp-Reports/2026", "REPORT", "Purchases by supplier")
    assert o["name"].startswith("Purchases by supplier 2026-04-01 to 2026-06-30 by invoice ")
    # without the tag everything counts
    assert rows(table(w, "PURCHASES_BY_VENDOR", fiscal_year=2026, span="Q2"))[-1][3] == "290.00"


# 17.1, 17.7: the files of all reports, and an order that changes nothing
def test_the_files_have_the_figures_of_the_page_and_a_second_order_makes_none(rep):
    w = shop(rep, "RPM")
    leave(w, invoice(w, customer(w, "Alder Synthetic"), row("Design", "1000.00"), date="2026-03-02"))
    for report in ALL:
        t = table(w, report, fiscal_year=2026)
        o, spec = order(w, report, fiscal_year=2026)
        assert [(s["name"], s["rows"]) for s in spec["sheets"]] == [(s["name"], [x["c"] for x in s["rows"]]) for s in t["sheets"]], report
        assert ([(c["says"], c["ok"]) for c in spec["checks"]], spec["notes"], o["files"]) == ([(c["says"], c["ok"]) for c in t["checks"]], t["notes"], []), report
        assert (o["fiscal_year"], o["version"], o["unchanged"]) == (2026, 1, False), report
    a = web(w, "book_report_make", report="PROFIT_LOSS", fiscal_year=2026)
    assert (a["version"], a["unchanged"]) == (1, True) and ask(w, "PROFIT_LOSS", fiscal_year=2026)["made"]["version"] == 1
    # a new entry: the page says that the file is older; the order that still waits takes the new figures and stays version 1
    enter(w, "OUT", out(w, "2026-06-09", "15.00", part(w, "Bank fees and interest"), what="Fees"))
    assert ask(w, "PROFIT_LOSS", fiscal_year=2026)["made"]["changed"] is True
    b = web(w, "book_report_make", report="PROFIT_LOSS", fiscal_year=2026)
    assert (b["version"], b["unchanged"]) == (1, False) and "changed" not in ask(w, "PROFIT_LOSS", fiscal_year=2026)["made"]
    listed = [(v["version"], v["state"]) for v in web(w, "output_list", report="BOOK_PROFIT_LOSS")["versions"]]
    assert listed == [(1, "REQUESTED")]


# 17.25: the writers of the files put two decimals behind every amount
def test_an_amount_in_a_currency_without_cents_is_written_as_it_is(rep):
    cols = [{"title": "Account", "type": "TEXT"}, {"title": "At the end", "type": "MONEY", "col": "close"}, {"title": "Currency", "type": "TEXT"}, {"title": "At the end in that currency", "type": "MONEY", "col": "foreign"}]
    b = {"title": "Account balances", "what": "DAYS", "from": "2026-01-01", "to": "2026-12-31", "basis": "INVOICE", "made": "2026-12-31", "company": "Synthetic", "notes": [], "checks": [],
         "sheets": [{"name": "Account balances", "columns": cols, "rows": [{"c": ["Synthetic yen", 450000, "JPY", 500000]}, {"c": ["Synthetic dollars", 690000, "USD", 500000]}, {"c": ["Chequing", 1000, None, None]}]}]}
    spec = rep["inst"].sql("SELECT public.tfai_rpt_spec(%s::jsonb, %s::jsonb)", [json.dumps({"report": "ACCOUNT_BALANCES"}), json.dumps(b)])[0][0]
    # 500,000 yen and 5,000.00 dollars, both in hundredths
    assert spec["sheets"][0]["rows"] == [["Synthetic yen", 450000, "JPY", 50000000], ["Synthetic dollars", 690000, "USD", 500000], ["Chequing", 1000, None, None]]


# 17.2: a balance is compared with the day before the year began, and a period without figures says so
def test_an_earlier_period_without_figures_is_named(yr):
    t = table(yr, "PROFIT_LOSS", fiscal_year=2026, compare="BEFORE")
    assert "There are no figures for the earlier period. The comparison is left out." in t["notes"] and titles(t) == ["CRA code", "Account", "Amount", "Percent of income"]
    t = table(yr, "PROFIT_LOSS", fiscal_year=2026, span="Q2", compare="BEFORE")
    assert titles(t)[:5] == ["CRA code", "Account", "Amount", "2026-01-01 to 2026-03-31", "Net change"]
    assert [x[3:6] for x in rows(t) if x[0] == "T"] == [["2,188.00", "700.00", "1,488.00"]]  # 2,200.00 of sales less 12.00; 1,000.00 less 300.00


# 17.26
def test_a_check_that_fails_stands_first_with_both_amounts(rep):
    w = firm(rep, "RPX")
    leave(w, invoice(w, customer(w, "Alder Synthetic"), row("Design", "1000.00"), date="2026-03-02"))
    # written past the invoices: no page and no tool of the program can do this
    post(w, kind="JOURNAL", date="2026-03-05", description="Entry without an invoice", lines=[dr(acc(w, "Customers owe us"), "70.00"), cr(acc(w, "Sales and services"), "70.00")])
    t = table(w, "AR_AGING", fiscal_year=2026)
    assert check(t)[0] == ("The total equals the balance of the account.", False, "Aged receivables", "1,130.00", "Customers owe us", "1,200.00")
    _, spec = order(w, "AR_AGING", fiscal_year=2026)
    assert (spec["checks"][0]["ok"], spec["checks"][0]["a"], spec["checks"][0]["b"]) == (False, 113000, 120000)
    assert all(c["ok"] for c in table(w, "TRIAL_BALANCE", fiscal_year=2026)["checks"])


# ---------------------------------------------------------------- 5. an account left out on purpose, and one without a code
# 17.11
def test_an_account_without_a_code_and_one_left_out_have_their_own_lists(rep):
    w = firm(rep, "RPL")
    for name, more in (("Gifts to staff", {}), ("Fines", {"left_out": "YES"})):
        a = call(w, "book_account_do", action="ADD", new_id=str(uuid.uuid4()), values={"name": name, "group": "EXPENSE", **more}, reason="Not a cost of the business")
        assert a["outcome"] == "RECORDED", a
    enter(w, "OUT", out(w, "2026-03-03", "80.00", part(w, "Gifts to staff"), what="Flowers"))
    enter(w, "OUT", out(w, "2026-03-04", "25.00", part(w, "Fines"), what="Parking ticket"))
    enter(w, "OUT", out(w, "2026-03-05", "300.00", part(w, "Office"), what="Chairs"))
    t = table(w, "TAX_LINES", fiscal_year=2026)
    r = rows(t)
    without, left = (next(i for i, x in enumerate(r) if x[2] == s) for s in ("Accounts without a CRA code", "Accounts left out on purpose"))
    assert (r[without + 1][1:], r[left + 1][1:]) == (["", "Gifts to staff", "80.00"], ["", "Fines", "25.00"])
    assert [x[2:] for x in r if x[0] == "T"][-1] == ["Costs (Schedule 125)", "300.00"]
    assert next(c for c in check(t) if c[0] == "Costs equal Schedule 125.")[1:] == (True, "Costs", "300.00", "Schedule 125", "300.00")
    assert rows(table(w, "PROFIT_LOSS", fiscal_year=2026))[-1][3] == "-405.00"  # the books hold all three


# ---------------------------------------------------------------- 6. what the fields say, and the days of a question (F-512)
FAULTS = (("PROFIT_LOSS", {"from": "2026-05-10", "to": "2026-05-01"}, {"to": "The last day is before the first."}),
          ("PROFIT_LOSS", {"from": "2026-13-01", "to": "2026-05-01"}, {"from": "Enter a day in the form 2026-07-15."}),
          ("PROFIT_LOSS", {"span": "DAYS"}, {"from": "Enter the day.", "to": "Enter the day."}),
          ("PROFIT_LOSS", {"from": "2026-01-01", "to": "2031-01-01"}, {"to": "Choose at most five years."}),
          ("PROFIT_LOSS", {"from": "2019-03-01", "to": "2019-03-31"}, {"to": "There is no fiscal year for these days."}),
          ("PROFIT_LOSS", {"from": "2025-07-01", "to": "2026-06-30"}, {"from": "A part of these days is kept in Wave. Choose days from 2026-01-01 on, or days up to 2025-12-31."}),
          ("PROFIT_LOSS", {"tag": "x" * 61}, {"tag": "At most 60 characters; 61 were typed."}),
          ("TRIAL_BALANCE", {"to": "2019-03-31"}, {"to": "There is no fiscal year for this day."}),
          ("TRIAL_BALANCE", {"tag": "Shop"}, {"tag": "This report has no tags."}),
          ("GL_DETAIL", {"from": "2025-07-01", "to": "2026-06-30"}, {"to": "Choose days of one fiscal year."}),
          ("GL_DETAIL", {"compare": "BEFORE"}, {"compare": "This report has no comparison."}),
          ("GL_DETAIL", {"accounts": [str(uuid.UUID(int=7))]}, {"accounts": "Choose an account of the list."}))


@pytest.mark.parametrize("report, p, says", FAULTS)
def test_a_field_says_what_is_wrong_and_no_file_is_made(yr, report, p, says):
    r = web(yr, "book_report", report=report, **p)
    assert ({f["field"]: f["says"] for f in r["faults"]}, {f["rule"] for f in r["faults"]}, "table" in r) == (says, {"F-512"}, False)
    assert faults(call(yr, "book_report_make", report=report, **p)) == says


def test_a_value_outside_its_list_is_refused(yr):
    for p, field in (({"report": "PROFIT"}, "report"), ({"basis": "CASH"}, "basis"), ({"view": "LONG"}, "view"), ({"compare": "MONTH"}, "compare"), ({"span": "Q5"}, "span"), ({"span": "PAY:2026-01-31"}, "span"),
                     ({"accounts": [str(uuid.UUID(int=7))]}, "accounts")):
        r = call(yr, "book_report", **{"report": "PROFIT_LOSS", "fiscal_year": 2026, **p})
        assert (r["ok"], r["code"], r["field"]) == (False, "E-INPUT", field)


# 17.7: the parts of a fiscal year
def test_the_parts_of_a_year_and_any_days(yr):
    def income(**p):
        t = table(yr, "PROFIT_LOSS", **p)
        return t["from"], t["to"], next(x[3] for x in rows(t) if x[0] == "S" and x[2] == "Income")

    assert income(fiscal_year=2026, span="Q1") == ("2026-01-01", "2026-03-31", "1,000.00")
    assert income(fiscal_year=2026, span="M06") == ("2026-06-01", "2026-06-30", "200.00")
    assert income(**{"from": "2026-05-20", "to": "2026-09-10"}) == ("2026-05-20", "2026-09-10", "2,600.00")  # 2,000.00, 200.00 and 500.00 less 100.00
    assert income() == ("2026-01-01", "2026-12-31", "3,600.00")
    t = table(yr, "TRIAL_BALANCE", fiscal_year=2026, span="Q1")
    assert (t["to"], "from" in t, rows(t)[0][3]) == ("2026-03-31", False, "9,000.00")


# 17.7: a fiscal year that begins on the last day of a month: February has no such day, and still no day is missing or counted twice
def test_the_parts_of_a_year_that_begins_on_31_august_follow_each_other(rep):
    year = {"F-052": "2025-08-31", "F-053": "2026-08-30", "F-054": "REGULAR", "F-056": "OPEN"}
    w = company(rep, "RPN", end="2026-08-30", periods=(year,), fye=(8, 30), first=2025)

    def part_of(span):
        t = table(w, "PROFIT_LOSS", fiscal_year=2025, span=span)
        return t["from"], t["to"]

    assert [part_of(f"Q{n}") for n in (1, 2, 3, 4)] == [("2025-08-31", "2025-11-29"), ("2025-11-30", "2026-02-27"), ("2026-02-28", "2026-05-30"), ("2026-05-31", "2026-08-30")]
    months = [part_of(f"M{n:02}") for n in range(1, 13)]
    assert (months[0], months[5], months[6], months[11]) == (("2025-08-31", "2025-09-29"), ("2026-01-31", "2026-02-27"), ("2026-02-28", "2026-03-30"), ("2026-07-31", "2026-08-30"))
    assert all(date.fromisoformat(b[0]) - date.fromisoformat(a[1]) == timedelta(days=1) for a, b in pairwise(months))


# 16.12: the last day of the fiscal year is a Sunday
def test_a_bank_account_in_dollars_is_worth_fridays_rate_on_the_last_sunday_of_the_year(rep):
    may = {"F-052": "2025-06-01", "F-053": "2026-05-31", "F-054": "REGULAR", "F-056": "OPEN"}
    w = company(rep, "RPS", usd=True, end="2026-05-31", periods=(may,), fye=(5, 31), first=2025)
    w["inst"].bank_rates(("USD", "2026-05-20", "1.36"), ("USD", "2026-05-22", "1.37"), ("USD", "2026-05-29", "1.38"), ("USD", "2026-06-01", "1.39"))
    us = money(w, "US account")
    enter(w, "IN", {**out(w, "2026-05-20", "6200.00", part(w, "Long-term loans")), "account": us, "what": "Loan of a friend"})  # 8,432.00
    enter(w, "OUT", {**out(w, "2026-05-20", "200.00", part(w, "Travel"), what="Bus to Buffalo"), "account": us})  # 272.00
    enter(w, "OUT", {**out(w, "2026-05-22", "1000.00", part(w, "Computers", **{"class": "50"}, in_service="2026-05-22", name="Laptop"), what="Laptop"), "account": us})  # 1,370.00
    # 5,000.00 dollars stand in the books at 6,790.00 and are worth 6,900.00
    seen = web(w, "book_check", fiscal_year=2025)["year_end"]
    assert [(x["amount_minor"], x["says"], x["basis"]["rate_date"]) for x in seen["rows"]] == [(11000, "Value at the year-end: USD 5,000.00 at 1.38, the rate of 2026-05-29", "2026-05-29")]
    assert web(w, "book_entries_do", action="YEAR_END", fiscal_year=2025, seen=seen["sha"])["outcome"] == "BOOKED"
    t = table(w, "ACCOUNT_BALANCES", fiscal_year=2025)
    assert (t["to"], titles(t)[-2:]) == ("2026-05-31", ["Currency", "At the end in that currency"])
    # the cost and the computer keep the rate of their own day
    assert rows(t) == page("""
  | 1774 | Computers            | |  1,370.00 |           | 1,370.00 | 1,370.00 |     |
  |      | US account           | |  8,542.00 |  1,642.00 | 6,900.00 | 6,900.00 | USD | 5,000.00
  | 3140 | Long-term loans      | |           |  8,432.00 | 8,432.00 | 8,432.00 |     |
  | 8231 | Exchange differences | |           |    110.00 |   110.00 |   110.00 |     |
  | 9200 | Travel               | |    272.00 |           |   272.00 |   272.00 |     |
T |      | Total                | | 10,184.00 | 10,184.00 |          |          |     |
""")
    r, c, v = next(x for x in figures(t) if x[0]["c"][1] == "US account" and x[1]["col"] == "close")
    f = press(w, "ACCOUNT_BALANCES", r, c, fiscal_year=2025)
    assert (v, f["sum"]) == (690000, 690000) and [(x["day"], x["amount"]) for x in f["rows"] if x["says"] == seen["rows"][0]["says"]] == [("2026-05-31", 11000)]
    t = table(w, "BALANCE_SHEET", fiscal_year=2025)
    assert next(x[3] for x in rows(t) if x[2] == "US account") == "6,900.00" and all(c["ok"] for c in t["checks"])


# ---------------------------------------------------------------- 7. a year that is kept in Wave
# 17.26
def test_a_year_in_wave_shows_the_report_of_wave_as_it_was_read(rep):
    w = outside(rep, "RPW")
    at(rep["inst"], END)
    assert (r := web(w, "book_report", report="TRIAL_BALANCE", fiscal_year=2025))["books"] == "WAVE" and r["wave"] == {"state": "MISSING", "others": []}
    balances(w)
    r = web(w, "book_report", report="TRIAL_BALANCE", fiscal_year=2025)
    names = {c: t for c, t, _ in CHART}
    want = [[c, names[c], *(f"{float(v):,.2f}" if v else None for v in sides(a))] for c, a in sorted(CLOSED.items())]
    assert (r["wave"]["state"], r["wave"]["columns"], r["wave"]["rows"], r["wave"]["count"], r["wave"]["exact"]) == ("READ", ["Code", "Account", "Debit", "Credit"], want, len(want), True)
    assert r["wave"]["file"]["source_id"] in r["wave"]["originals"] and "table" not in r
    no = call(w, "book_report_make", report="TRIAL_BALANCE", fiscal_year=2025)
    assert (no["code"], no["reason"]) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS")
    # the two reports of wages do not depend on who keeps the books
    assert web(w, "book_report", report="PAYROLL", fiscal_year=2025)["books"] == "PAY"
    got = web(w, "book_report", fiscal_year=2025)
    assert (got["view"], got["books"], len(got["reports"]), [x["report"] for x in got["reports"] if x["what"] == "PAY"]) == ("LIST", "WAVE", 15, ["PAYROLL", "PAYROLL_BENEFITS"])


# ---------------------------------------------------------------- 8. who may do what, and the papers of own books
def test_the_user_of_a_cpa_sees_the_list_and_what_was_released(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "rpw")
    inst = w["inst"]
    for k in ("K1", "K2"):
        year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w[k]])[0][0]
        inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w[k], me(w, "ada")["id"], year])
    p = {"report": "TRIAL_BALANCE", "fiscal_year": 2026}
    a = by(w, "uma", "book_report", "K1", **p)
    assert (a["held"], a["view"], len(a["reports"]), "table" in a) == (True, "LIST", 15, False)
    assert by(w, "uma", "book_report_make", "K1", **p)["code"] == "E-AUTH-ROLE"
    assert [by(w, "uma", t, "K2", **p)["code"] for t in ("book_report", "book_report_make")] == ["E-NOT-FOUND", "E-AUTH-ROLE"]
    b = by(w, "ada", "book_report", "K1", **p)
    assert (b["view"], "held" in b, b["table"]["title"]) == ("REPORT", False, "Trial balance")
    # the CPA's own AI reads the same and may order the file: nothing in the books changes by it
    assert ai(w, "ada", "book_report", "K1", **p)["table"]["sheets"] == b["table"]["sheets"] and ai(w, "ada", "book_report_make", "K1", **p)["state"] == "REQUESTED"


def test_a_paper_of_a_year_that_is_kept_here_does_not_speak_of_another_ledger(rep):
    w = shop(rep, "RPO")
    r = web(w, "output_request", report="TRIAL_BALANCE", fiscal_year=2026)
    spec = w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND id = %s", [w["bk"].cid, r["output_id"]])[0][0]
    assert "ledger export" not in json.dumps(spec)
