# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the change to own books on the first day of a fiscal year, in five steps (banking 0068: change_run.sql; R-269 and R-276; criteria 15.37 to
15.41; field rules F-510 and F-511): the year, the trial balance of the day before, every account of it against one here, the open invoices and bills, the checks with
their figures, "Take over" and "Undo", a new company without earlier books, and who may do it. The page has its tests in worker/test/change.test.mjs. Every name,
number and amount is made up; every expected value is worked out here by hand."""
import json
import uuid
from datetime import timedelta

import pytest

from .b19_world import Books
from .platform_world import platform
from .test_bill_papers import acc
from .test_bill_papers import do as bill
from .test_book_accounts import journal, points
from .test_invoice_review import press, sold
from .test_ledger_book import bank, ledger, sides
from .test_rights import ai, by
from .test_sale_papers import NOW, count
from .test_settle_papers import OFF, balance, confirm, given, last, money, settle, tell
from .test_trade_records import call, faults
from .test_wp01_settings import TAX, Y2026, account, fiscal, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account, pdf_reading
from .test_wp06_cpa import record
from .test_wp11_calendar import step as run
from .test_wp12_desk import make
from .test_wp13_invoices import export, web
from .test_wp14_payroll import clock, do, no
from .test_wp15_registers import made
from .test_year_import import CASH, HST, OFFICE, SALES, SHARES, bring, pages, trial
from .test_year_import import NOW as DECEMBER
from .test_year_import import firm as wave_firm

DAY, LAST = "2026-01-01", "2025-12-31"
# the accounts of the earlier program: code, name, type
CHART = [("1010", "Chequing", "Cash and Bank"), ("1020", "US account", "Cash and Bank"), ("1200", "Accounts receivable", "Asset"), ("1500", "Computer equipment", "Asset"), ("1990", "Suspense", "Asset"), ("2000", "Accounts payable", "Liability"),
         ("2100", "Corporate card", "Credit Card"), ("2210", "GST/HST", "Liability"), ("3500", "Common shares", "Equity"), ("3800", "Retained earnings", "Equity"), ("4000", "Consulting revenue", "Income"),
         ("5200", "Office supplies", "Operating Expense"), ("5900", "Depreciation", "Operating Expense")]
# what stands on them at the end of 2025, debit positive; both sides have 28,200.00
CLOSED = {"1010": "10000.00", "1200": "5650.00", "1500": "3000.00", "1990": "75.00", "2000": "-1130.00", "2100": "-450.00", "2210": "-520.00", "3500": "-100.00", "3800": "-6000.00", "4000": "-20000.00", "5200": "9475.00"}
# the same year as a general ledger: what was there on its first day, and its rows
STOOD = {"1010": "3100.00", "1500": "3000.00", "3500": "-100.00", "3800": "-6000.00"}
MOVED = [("2025-03-31", "Consulting March", {"1010": "15000.00", "4000": "-15000.00"}), ("2025-06-30", "Office supplies", {"5200": "8025.00", "1010": "-8025.00"}),
         ("2025-11-20", "Maple Market S-101", {"1200": "3390.00", "4000": "-3000.00", "2210": "-390.00"}), ("2025-12-10", "Cedar Paper B-77", {"5200": "1000.00", "2210": "130.00", "2000": "-1130.00"}),
         ("2025-12-15", "Birch Studio S-102", {"1200": "2260.00", "4000": "-2000.00", "2210": "-260.00"}), ("2025-12-20", "Card purchase", {"5200": "450.00", "2100": "-450.00"}), ("2025-12-28", "Not known", {"1990": "75.00", "1010": "-75.00"})]
OWED_US = [("Maple Market", "S-101", "2025-11-20", "2025-12-20", "3390.00"), ("Birch Studio", "S-102", "2025-12-15", "2026-01-14", "2260.00")]
WE_OWE = [("Cedar Paper Ltd", "B-77", "2025-12-10", "2026-01-09", "1130.00")]


@pytest.fixture(scope="module")
def chg(tmp_path_factory, bootstrapped):
    """The installation of these tests in July 2026. The clock stands still for all of it, so every test sets its day; every test has companies of its own."""
    w = made(tmp_path_factory, "chg", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    w["inst"].bank_rates(("USD", "2025-12-01", "1.4"), ("USD", "2026-06-10", "1.38"))
    return w


def firm(w, name, usd=None, chart=False, new=False):
    """A company that kept its books of 2025 in another program: an account with 10,000.00 and a card with 450.00 owed on the first day of 2026.
    usd: a US dollar account with this balance; chart: the chart of the other program is on file; new: the company began on that day."""
    at(w["inst"], NOW)
    inst, bk = w["inst"], Books(w["inst"], name)
    n = {"inst": inst, "bk": bk, "name": f"CO-{name} Synthetic", "card": new_account(bk, "5511", kind="CARD", name="Corporate card")}
    opened = {bk.acct: ("4321", {"F-066": "0.00" if new else "10000.00"}), n["card"]: ("5511", {"F-066": "0.00" if new else "450.00"})}
    if usd:
        n["usd"] = new_account(bk, "7777", currency="USD", name="US account")
        opened[n["usd"]] = ("7777", {"F-063": "USD", "F-066": usd})
    now = web(n, "settings_get")["accepted"]
    p = profile(**{"F-010": n["name"], **({"F-016": DAY} if new else {})})
    n["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4=opened[a["account_id"]][0]), **a, **opened[a["account_id"]][1]} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], unresolved=[], content=dict(
        now["content"], profile=p, fiscal=fiscal(periods=(Y2026,), first=2026) if new else fiscal(), tax={**TAX, "F-038": max(TAX["F-038"], p["F-016"])}, accounts=accounts))["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    if not new:
        web(n, "invoice_series_set", expense="P", income="Tam")
    if chart:
        export(n, f"Chart of Accounts\nExported {LAST}\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{t},{k},Active\n" for c, t, k in CHART if c != "1020"), "CHART_OF_ACCOUNTS",
               {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    return n


def balances(w, *over, day=LAST, of=CLOSED):
    """The trial balance of the earlier program for the end of this day; over: accounts with another balance."""
    v, names = {**of, **dict(over)}, {c: t for c, t, _ in CHART}
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{','.join(sides(a))}\n" for c, a in sorted(v.items())) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), f"trial balance {uuid.uuid4().hex[:6]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=day, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    if day > LAST:
        return r
    assert r["ok"], r
    return src


def aging(w, kind, rows):
    who = {"AR_AGING": "Customer", "AP_AGING": "Supplier"}[kind]
    return export(w, f"Aging\nAs of {LAST}\n\n{who},Number,Date,Due,Total\n" + "".join(",".join(r) + "\n" for r in rows) + "Total,,,,\n", kind, {"party": who, "document": "Number", "date": "Date", "due": "Due", "total": "Total"})


def books_of(w):
    """The general ledger of 2025 as rows of its export."""
    return [(c, "", "Starting Balance", *sides(v)) for c, v in STOOD.items()] + [(c, day, text, *sides(v)) for day, text, amounts in MOVED for c, v in amounts.items()]


def see(w):
    return web(w, "change_over_get")


def plan(w):
    return see(w)["plan"]


def step(w, action, **p):
    """One step as the page sends it, with the version that the page showed; the raw answer."""
    return call(w, "change_over_do", action=action, **{**({} if action == "START" else {"version_no": see(w).get("version_no")}), **p})


def done(w, action, **p):
    r = step(w, action, **p)
    assert r.get("outcome") == ("BOOKED" if action == "TAKE" else "RECORDED"), r
    return r


def begin(w, first_day=DAY, books="WAVE"):
    return done(w, "START", first_day=first_day, books=books)


def choose(w, picks):
    """The form of the accounts: every row with what the page shows, and the choices of the person."""
    return done(w, "ACCOUNTS", rows=[{"key": r["key"], "account": picks.get(r["key"], r.get("value", ""))} for r in plan(w)["rows"]])


def three(w):
    """What a person decides in these books without an imported chart."""
    return {"1500": acc(w, "Computers"), "4000": "NEW:INCOME", "5200": acc(w, "Office")}


def stands(w):
    return {c["code"]: c["state"] for c in plan(w)["checks"]}


def found(w, code):
    return next(c for c in plan(w)["checks"] if c["code"] == code)


def take(w):
    return step(w, "TAKE", seen=plan(w)["seen"])


def stops(w):
    """Why "Take over" is refused, with the figures of each check."""
    r = take(w)
    assert (r["code"], r["reason"]) == ("E-CHANGE-OVER", "STOPS"), r
    return r["items"]


def source(w):
    return dict(w["inst"].sql("SELECT f.end_date::text, b.source FROM tfai_book b JOIN tfai_fiscal_period f ON f.company_id = b.company_id AND f.id = b.period_id WHERE b.company_id = %s", [w["bk"].cid]))


def lines(w, no):
    """The lines of an entry as (account, debit, credit)."""
    return [x[:3] for x in last(w, no)[2]]


def papers(w, side="INCOME"):
    return {x["number"]: x for x in web(w, "bill_list", side=side)["rows"]}


def ready(w, chart=False):
    """The five steps done, with the first statement of the bank account: only "Take over" is left."""
    begin(w)
    balances(w)
    aging(w, "AR_AGING", OWED_US)
    aging(w, "AP_AGING", WE_OWE)
    if not chart:
        choose(w, three(w))
    return bank(w, DAY, "2026-01-31", [("2026-01-12", "MAPLE MARKET S-101", "3390.00")], "10000.00")


OPENED = [("Chequing", 1000000, 0), ("Customers owe us", 565000, 0), ("Computers", 300000, 0), ("To be clarified", 7500, 0), ("We owe suppliers", 0, 113000), ("Corporate card", 0, 45000), ("HST", 0, 52000), ("Common shares", 0, 10000), ("Retained earnings", 0, 1652500)]


# ---------------------------------------------------------------- 1. the five steps, left and continued (R-269)
# 15.37
def test_five_steps_over_two_days_give_one_opening_entry_and_the_open_papers(chg):
    w = firm(chg, "CHA")
    r = see(w)
    assert (r["state"], r["may"], r["next_day"], r["next_known"], r["books"]) == ("NONE", True, DAY, True, "WAVE")
    assert [(y["fiscal_year"], y["from"], y["to"], y.get("why")) for y in r["years"]] == [(2025, "2025-01-01", LAST, "FILED"), (2026, DAY, "2026-12-31", None)]
    # 1. the year: the draft is there, and nothing else
    x = begin(w)
    assert (x["state"], x["version_no"], x["first_day"]) == ("DRAFT", 1, DAY) and step(w, "START", first_day=DAY, books="WAVE")["outcome"] == "UNCHANGED"
    p = plan(w)
    assert (p["kind"], p["last_day"], p["end_day"], p["year"], p["trial"], p["rows"], p["ready"]) == ("WAVE", LAST, "2026-12-31", 2026, {"state": "MISSING"}, [], False) and stands(w) == {"TRIAL": "STOP"}
    # 2. the trial balance; 3. names, bank accounts and words say eight accounts, a person decides three
    src = balances(w)
    p = plan(w)
    assert {k: p["trial"][k] for k in ("state", "source_id", "rows", "debit_minor", "credit_minor", "difference_minor")} == {"state": "READ", "source_id": src, "rows": 11, "debit_minor": 2820000, "credit_minor": 2820000, "difference_minor": 0}
    assert {q["key"]: (q.get("basis"), q.get("own"), q["amount_minor"]) for q in p["rows"]} == {
        "1010": ("BANK", "Chequing", 1000000), "1200": ("PURPOSE", "Customers owe us", 565000), "1500": (None, None, 300000), "1990": ("PURPOSE", "To be clarified", 7500), "2000": ("PURPOSE", "We owe suppliers", -113000), "2100": ("BANK", "Corporate card", -45000),
        "2210": ("PURPOSE", "HST", -52000), "3500": ("NAME", "Common shares", -10000), "3800": ("NAME", "Retained earnings", -600000), "4000": (None, None, -2000000), "5200": (None, None, 947500)}
    assert (found(w, "ACCOUNTS")["state"], found(w, "ACCOUNTS")["open"]) == ("STOP", 3)
    choose(w, three(w))
    assert {q["key"]: (q["basis"], q["own"], q["group"]) for q in plan(w)["rows"] if q["key"] in ("1500", "4000", "5200")} == {"1500": ("CHOSEN", "Computers", "ASSET"), "4000": ("NEW", "Consulting revenue", "INCOME"), "5200": ("CHOSEN", "Office", "EXPENSE")}
    # 4. the open invoices and bills of the two aging reports; the page sends its rows back
    assert {s: z["from"] for s, z in plan(w)["papers"].items()} == {"INCOME": "NONE", "EXPENSE": "NONE"} and (found(w, "INVOICES")["papers_minor"], found(w, "INVOICES")["account_minor"]) == (0, 565000)
    aging(w, "AR_AGING", OWED_US)
    aging(w, "AP_AGING", WE_OWE)
    fields = ("party", "number", "day", "due", "amount")
    for side, rows in (("INCOME", OWED_US), ("EXPENSE", WE_OWE)):
        z = plan(w)["papers"][side]
        assert z["from"] == "AGING" and [tuple(q[f] for f in fields) for q in z["rows"]] == rows and {q["currency"] for q in z["rows"]} == {"CAD"}
        done(w, "PAPERS", side=side, rows=[{f: q[f] for f in (*fields, "currency")} for q in z["rows"]])
        assert plan(w)["papers"][side]["from"] == "PERSON"
    # 5. the checks: a bank account without a statement, no ledger to compare with, 75.00 to be clarified and an account without a CRA code stop nothing
    assert stands(w) == {"TRIAL": "OK", "ACCOUNTS": "OK", "INVOICES": "OK", "BILLS": "OK", "BANK": "NOTE", "PRIOR": "NOTE", "CLARIFY": "NOTE", "CODES": "NOTE"}
    assert (found(w, "PRIOR")["why"], found(w, "CLARIFY")["amount_minor"], found(w, "CODES")["names"]) == ("NONE", 7500, ["Consulting revenue"]) and count(w, "tfai_entry") == 0 and source(w)["2026-12-31"] == "WAVE"
    version = see(w)["version_no"]
    # the next day the page goes on where it was left; the first statement is there now
    at(w["inst"], NOW + timedelta(days=1))
    st = bank(w, DAY, "2026-01-31", [("2026-01-12", "MAPLE MARKET S-101", "3390.00")], "10000.00")
    p = plan(w)
    assert (see(w)["version_no"], p["ready"], p["total_minor"]) == (version, True, 1872500)
    assert [(b["name"], b["state"], b.get("why"), b["books_minor"], b.get("statement_minor")) for b in p["banks"]] == [("Chequing", "OK", None, 1000000, 1000000), ("Corporate card", "NOTE", "NO_STATEMENT", 45000, None)]
    x = done(w, "TAKE", seen=p["seen"])
    assert (x["state"], x["entry_no"], x["papers"], x["first_day"]) == ("TAKEN", 1, 3, DAY)
    # one opening entry with every balance; what was earned before stands in the retained earnings
    assert last(w, 1)[:2] == (1, "POSTED") and lines(w, 1) == OPENED
    # every open paper has an entry of its own, which changes no balance
    assert [lines(w, n) for n in (2, 3, 4)] == [[("Customers owe us", 339000, 0), ("Customers owe us", 0, 339000)], [("Customers owe us", 226000, 0), ("Customers owe us", 0, 226000)], [("We owe suppliers", 113000, 0), ("We owe suppliers", 0, 113000)]] and count(w, "tfai_entry") == 4
    assert {a: balance(w, a) for a, *_ in OPENED} == {a: d - c for a, d, c in OPENED}
    assert {k: (x["customer"], x["date"], x["end"], x["total"], x["open"], x["state"], x["opening"], "missing" in x) for k, x in {**papers(w), **papers(w, "EXPENSE")}.items()} == {
        "S-101": ("Maple Market", "2025-11-20", "2025-12-20", "3,390.00", "3,390.00", "OVERDUE", DAY, False), "S-102": ("Birch Studio", "2025-12-15", "2026-01-14", "2,260.00", "2,260.00", "OVERDUE", DAY, False),
        "B-77": ("Cedar Paper Ltd", "2025-12-10", "2026-01-09", "1,130.00", "1,130.00", "OVERDUE", DAY, False)}
    t = see(w)["taken"]
    assert (see(w)["state"], {k: t[k] for k in ("first_day", "kind", "entry_no", "total_minor", "invoices", "bills", "later")}) == ("TAKEN", {"first_day": DAY, "kind": "WAVE", "entry_no": 1, "total_minor": 1872500, "invoices": 2, "bills": 1, "later": 0}) and t["by"]
    assert "The books are kept here from 2026-01-01. The opening balances are entry 1." in json.dumps(web(w, "log_list", limit=200))
    # the year before stays with the earlier program, and a report of it for the new year is not taken any more
    assert source(w) == {LAST: "WAVE", "2026-12-31": "OWN"}
    r = balances(w, day="2026-06-30")
    assert (r["code"], r["reason"]) == ("E-BOOK-SOURCE", "OWN_BOOKS")
    assert step(w, "START", first_day=DAY, books="WAVE")["reason"] == "OWN"
    # an opening paper belongs to the change; only a payment, a credit or a write-off closes it
    x = bill(w, papers(w)["S-102"], "VOID", version_no=1, reason="Because")
    assert (x["code"], x["reason"]) == ("E-BILL-STATE", "OPENING")
    # the money of the first invoice came in January: the bank line finds it
    confirm(w, st, "MAPLE MARKET S-101")
    assert (papers(w)["S-101"]["state"], papers(w)["S-101"]["open"], balance(w, "Customers owe us"), balance(w, "Chequing")) == ("PAID", "0.00", 226000, 1339000)
    assert (see(w)["taken"]["later"], see(w)["taken"]["later_nos"]) == (1, [5])


# ---------------------------------------------------------------- 2. what stops the change, with its figures (R-269, F-510, F-511)
# 15.38
def test_every_difference_stops_the_change_and_is_named_with_its_figures(chg):
    w = firm(chg, "CHB")
    # a year that is filed, a day that is no first day and a year that is not in the settings
    for day in ("2025-01-01", "2026-02-01", "2027-01-01", ""):
        assert faults(step(w, "START", first_day=day, books="WAVE")) == {"first_day": "The next possible day is 2026-01-01."}, day
    assert faults(step(w, "START", first_day=DAY, books="PAPER")) == {"books": "Choose an entry of the list."} and see(w)["state"] == "NONE"
    begin(w)
    # no answer about accounts before there is a trial balance
    x = step(w, "ACCOUNTS", rows=[])
    assert (x["code"], x["reason"], x["state"]) == ("E-CHANGE-OVER", "TRIAL", "MISSING")
    aging(w, "AR_AGING", OWED_US)
    aging(w, "AP_AGING", WE_OWE)
    bank(w, DAY, "2026-01-31", [("2026-01-05", "CARD SALES WEEK 1", "100.00")], "10000.00")
    # both sides of the trial balance
    balances(w, ("5200", "9485.00"))
    assert faults(step(w, "ACCOUNTS", rows=[{"key": "1500", "account": "NEW:FURNITURE"}, {"key": "3800", "account": "NEW:EQUITY"}, {"key": "4000", "account": str(uuid.uuid4())}])) == {
        "account_1": "Choose an account.", "account_2": "An account with this name exists here. Choose it in the list.", "account_3": "Choose an account."}
    x = step(w, "ACCOUNTS", rows=[{"key": "7777", "account": acc(w, "Office")}])
    assert (x["code"], x["field"]) == ("E-VALUE-CHANGED", "rows")
    assert stops(w) == ["TRIAL 28210.00 28200.00", "ACCOUNTS 3"]
    choose(w, three(w))
    assert stops(w) == ["TRIAL 28210.00 28200.00"] and found(w, "TRIAL")["difference_minor"] == 1000
    # the open invoices against the account of the customers
    balances(w, ("1200", "5600.00"), ("1500", "3050.00"))
    assert stops(w) == ["INVOICES 5650.00 5600.00"] and found(w, "INVOICES")["difference_minor"] == 5000
    # the open bills against the account of the suppliers
    balances(w, ("2000", "-1100.00"), ("1500", "2970.00"))
    assert stops(w) == ["BILLS 1130.00 1100.00"]
    # the bank account against its first statement
    balances(w, ("1010", "10010.00"), ("1500", "2990.00"))
    assert stops(w) == ["BANK 10010.00 10000.00"] and plan(w)["banks"][0]["difference_minor"] == 1000
    # everything agrees; a page that shows older figures does not take over
    old = plan(w)["seen"]
    balances(w)
    assert plan(w)["ready"] and plan(w)["seen"] != old
    x = step(w, "TAKE", seen=old)
    assert (x["code"], x["field"]) == ("E-VALUE-CHANGED", "seen")
    x = step(w, "TAKE", seen=plan(w)["seen"], version_no=1)
    assert (x["code"], x["version_no"], x["state"]) == ("E-STATE-TRANSITION", see(w)["version_no"], "DRAFT")
    # a year that has begun in the earlier program
    assert balances(w, day="2026-03-31")["ok"]
    x = take(w)
    assert (x["code"], x["items"], x["next"]) == ("E-CHANGE-OVER", ["YEAR WAVE"], "2027-01-01") and found(w, "YEAR")["next_day"] == "2027-01-01"
    assert faults(step(w, "START", first_day=DAY, books="WAVE")) == {"first_day": "The next possible day is 2027-01-01. Add this fiscal year in the settings first."}
    assert (see(w)["next_day"], see(w)["next_known"]) == ("2027-01-01", False) and count(w, "tfai_entry") == 0 and set(source(w).values()) == {"WAVE"}
    # earlier books are on file: the company is not new
    assert faults(step(w, "START", first_day=DAY, books="NEW"))["books"] == "There are reports of earlier books. Choose the other entry."


# ---------------------------------------------------------------- 3. the entries of the CPA and what is to be clarified (R-269)
def adjusted(w, key, text, debit, credit, amount):
    """An entry of the CPA for the last day of 2025, recorded now; its id."""
    w["src"], w["rec"] = pdf_reading(w["bk"], [(f"{key}.date", LAST), (f"{key}.description", text), (f"{key}.line.1.account_code", debit), (f"{key}.line.1.debit", amount), (f"{key}.line.2.account_code", credit), (f"{key}.line.2.credit", amount)], kind="OTHER", label="cpa-entry")
    r = record(w, locator=key, kind="BOOK", reason="The CPA sent it with the return")
    assert r["ok"], r
    return w["inst"].sql("SELECT id::text FROM tfai_cpa_adjustment WHERE company_id = %s AND locator = %s", [w["bk"].cid, key])[0][0]


# 15.39
def test_an_entry_of_the_cpa_that_the_trial_balance_lacks_is_named_and_offered(chg):
    w = firm(chg, "CHC", chart=True)
    ready(w, chart=True)
    # with the chart of the earlier program every account is known, and the bank account and the card have one account each
    assert {q["key"]: (q["basis"], q["own"]) for q in plan(w)["rows"]} == {
        "1010": ("BANK", "Chequing"), "1200": ("PURPOSE", "Customers owe us"), "1500": ("MATCH", "Computer equipment"), "1990": ("PURPOSE", "To be clarified"), "2000": ("PURPOSE", "We owe suppliers"), "2100": ("BANK", "Corporate card"), "2210": ("PURPOSE", "HST"),
        "3500": ("MATCH", "Common shares"), "3800": ("MATCH", "Retained earnings"), "4000": ("MATCH", "Consulting revenue"), "5200": ("MATCH", "Office supplies")}
    names = lambda state: {n for n, in w["inst"].sql("SELECT name FROM tfai_chart_account WHERE company_id = %s AND state = %s", [w["bk"].cid, state])}
    assert not [n for n in names("ACTIVE") if n.startswith(("Chequing ", "Corporate card "))] and plan(w)["ready"]
    # the CPA wrote 600.00 of depreciation into the year that was filed
    at(w["inst"], NOW + timedelta(hours=1))
    a = adjusted(w, "aje_1", "Depreciation of the year", "5900", "1500", "600.00")
    k, c = found(w, "PRIOR"), plan(w)["cpa"][0]
    assert (k["state"], k["cpa"], "ask" in k, [(i["name"], i["here_minor"], i["prior_minor"], i["difference_minor"]) for i in k["items"]]) == ("STOP", 1, False, [("Computer equipment", 300000, 240000, 60000), ("Depreciation", 0, 60000, -60000)])
    assert (c["id"], c["day"], c["text"], c["place"], c["taken"]) == (a, LAST, "Depreciation of the year", "NOT_IN_LEDGER", False) and [(x["account"], x.get("debit_minor") or 0, x.get("credit_minor") or 0) for x in c["lines"]] == [("5900", 60000, 0), ("1500", 0, 60000)]
    assert stops(w) == ["PRIOR 3000.00 2400.00"]
    x = step(w, "CPA", entry=str(uuid.uuid4()), take="YES")
    assert (x["code"], x["field"]) == ("E-NOT-FOUND", "entry")
    computer = lambda: next((q["ledger_minor"], q.get("cpa_minor"), q["amount_minor"]) for q in plan(w)["rows"] if q["key"] == "1500")
    done(w, "CPA", entry=a, take="YES")
    assert (found(w, "PRIOR")["state"], computer(), plan(w)["total_minor"], plan(w)["ready"]) == ("OK", (300000, -60000, 240000), 1812500, True)
    done(w, "CPA", entry=a, take="NO")
    assert (found(w, "PRIOR")["state"], computer()) == ("STOP", (300000, None, 300000))
    done(w, "CPA", entry=a, take="YES")
    # a newer trial balance has the entry: the answer was given for the older one, so nothing counts twice, and a person is asked again
    at(w["inst"], NOW + timedelta(hours=2))
    balances(w, ("1500", "2400.00"), ("5900", "600.00"))
    c, k = plan(w)["cpa"][0], found(w, "PRIOR")
    assert (c["place"], c["taken"], "left" in c, k["state"], k["ask"], computer()) == ("UNCLEAR", False, False, "STOP", 1, (240000, None, 240000)) and stops(w) == ["PRIOR UNCLEAR 1"]
    done(w, "CPA", entry=a, take="YES")
    assert (computer(), found(w, "PRIOR")["state"]) == ((240000, -60000, 180000), "OK")
    done(w, "CPA", entry=a, take="NO")
    assert (plan(w)["cpa"][0]["left"], plan(w)["cpa"][0]["taken"], computer(), found(w, "PRIOR")["state"]) == (True, False, (240000, None, 240000), "OK")
    # the 75.00 are named and stop nothing
    assert (found(w, "CLARIFY")["state"], found(w, "CLARIFY")["amount_minor"]) == ("NOTE", 7500)
    assert (done(w, "TAKE", seen=plan(w)["seen"])["entry_no"], lines(w, 1)) == (1, [("Chequing", 1000000, 0), ("Customers owe us", 565000, 0), ("Computer equipment", 240000, 0), ("To be clarified", 7500, 0), ("We owe suppliers", 0, 113000), ("Corporate card", 0, 45000), ("HST", 0, 52000), ("Common shares", 0, 10000), ("Retained earnings", 0, 1592500)])
    # an account of the earlier chart that gave its place to one here is put away
    assert {"Accounts receivable", "Accounts payable", "GST/HST", "Suspense"} <= names("ARCHIVED") and {"Chequing", "Corporate card", "Computer equipment", "Common shares", "Retained earnings", "Consulting revenue", "Office supplies", "Depreciation"} <= names("ACTIVE")
    # the 75.00 stay as a question of the year until an entry clears them
    assert points(w)["OPENING_CLARIFY"] == 1
    journal(w, "2026-02-01", "75.00", acc(w, "Office supplies"), acc(w, "To be clarified"), what="Stamps of December")
    assert balance(w, "To be clarified") == 0 and "OPENING_CLARIFY" not in points(w)


# 15.38, 15.39
def test_the_balances_are_compared_with_the_ledger_of_the_year_before(chg):
    w = firm(chg, "CHD", chart=True)
    ready(w, chart=True)
    # a ledger that ends in November cannot say how the year closed
    ledger(w, [r for r in books_of(w) if r[1] < "2025-12-01"], "2025-01-01", "2025-11-30")
    k = found(w, "PRIOR")
    assert (k["state"], k["why"], k["until"], plan(w)["ready"]) == ("NOTE", "SHORT", "2025-11-30", True)
    ledger(w, books_of(w), "2025-01-01", LAST)
    assert (found(w, "PRIOR")["state"], found(w, "PRIOR")["items"]) == ("OK", [])
    # an account that gets another name here is still compared with itself
    choose(w, {"5200": acc(w, "Office")})
    assert found(w, "PRIOR")["state"] == "OK"
    balances(w, ("1500", "2400.00"), ("5900", "600.00"))
    assert [(i["name"], i["here_minor"], i["prior_minor"]) for i in found(w, "PRIOR")["items"]] == [("Computer equipment", 240000, 300000), ("Depreciation", 60000, 0)] and stops(w) == ["PRIOR 2400.00 3000.00"]
    balances(w)
    assert done(w, "TAKE", seen=plan(w)["seen"])["papers"] == 3


# ---------------------------------------------------------------- 4. open papers: what is known here, credits, other currencies (R-269, F-511)
# 15.37
def test_known_invoices_credits_and_foreign_papers_come_over_and_can_be_settled(chg):
    w = firm(chg, "CHE", usd="0.00")
    src, *_ = sold(w, "Maple Market", "3390.00", "2025-11-20", "S-101", tax="390.00", subtotal="3000.00", due_date="2025-12-20")
    press(w, src)
    begin(w)
    balances(w, of={"1010": "10000.00", "1200": "4650.00", "1500": "3000.00", "2000": "-1080.00", "2100": "-450.00", "2210": "-520.00", "3500": "-100.00", "3800": "-15500.00"})
    choose(w, {"1500": acc(w, "Computers")})
    # without an aging report the invoices that are open here are proposed
    z = plan(w)["papers"]["INCOME"]
    assert (z["from"], [(q["number"], q["amount"], q["source_id"]) for q in z["rows"]], see(w)["originals"][src]["file_id"] != "") == ("KNOWN", [("S-101", "3390.00", src)], True)
    aging(w, "AR_AGING", [("Maple Market", "S-101", "", "", "3390.00"), ("Birch Studio", "CN-9", "2025-12-18", "", "-100.00"), ("Denver Tools", "D-5", "2025-12-01", "2026-06-30", "1360.00")])
    aging(w, "AP_AGING", [("Cedar Paper Ltd", "B-77", "2025-12-10", "2026-01-09", "1130.00"), ("Granite Insurance", "C-3", "2025-12-22", "", "-50.00")])
    a, b, c = plan(w)["papers"]["INCOME"]["rows"]
    assert (a["source_id"], a["day"], a["due"], a["gst_minor"]) == (src, "2025-11-20", "2025-12-20", 39000) and (b["amount_minor"], c["currency"], c["amount"]) == (-10000, "CAD", "1360.00") and (found(w, "INVOICES")["state"], found(w, "BILLS")["state"]) == ("OK", "OK")
    # every field of the rows is checked; nothing is kept while one is wrong
    row = lambda **p: {"party": "Maple Market", "number": "X-1", "day": "2025-12-01", "amount": "10.00", **p}
    version = see(w)["version_no"]
    wrong = [row(day=DAY), row(day="12/01/2025"), row(due="2025-11-30"), {}, row(amount="ten"), row(currency="XXX"), row(currency="JPY", amount="100.50"), row(currency="USD", amount="100.00", cad="-5.00"), row(party="x" * 121)]
    assert faults(step(w, "PAPERS", side="INCOME", rows=wrong)) == {
        "rows_1_day": "Enter a day before 2026-01-01.", "rows_2_day": "Enter a day in the form 2026-07-15.", "rows_3_due": "The due date is before the day of the invoice.", "rows_5_amount": "Enter an amount from 0.00 to 999,999,999.99.", "rows_6_currency": "Choose a currency of the list.",
        "rows_7_amount": "An amount in JPY has at most 0 decimals.", "rows_8_cad": "Both amounts have a minus, or none of them.", "rows_9_party": "At most 120 characters; 121 were typed."} and see(w)["version_no"] == version
    x = step(w, "PAPERS", side="BOTH", rows=[])
    assert (x["code"], x["field"]) == ("E-INPUT", "side")
    # a row without its day or its amount is kept and holds the change
    done(w, "PAPERS", side="INCOME", rows=[{"party": "Maple Market", "amount": "10.00"}, {"number": "X-2", "day": "2025-12-01"}])
    assert [q["missing"] for q in plan(w)["papers"]["INCOME"]["rows"]] == [["day"], ["party", "amount"]] and found(w, "INVOICES")["missing"] == 2
    # the reports are read again, and the third invoice is in US dollars: first at the rate of its day, then with the amount of the earlier books
    done(w, "PAPERS", side="INCOME")
    assert plan(w)["papers"]["INCOME"]["from"] == "AGING"
    keep = lambda q: {k: q[k] for k in ("party", "number", "day", "due", "currency", "amount", "source_id") if k in q}
    done(w, "PAPERS", side="INCOME", rows=[keep(a), keep(b), {**keep(c), "currency": "USD", "amount": "1,000.00"}])
    q = plan(w)["papers"]["INCOME"]["rows"][2]
    assert (q["cad_minor"], q["rated"], found(w, "INVOICES")["difference_minor"]) == (140000, True, 4000)
    done(w, "PAPERS", side="INCOME", rows=[keep(a), keep(b), {**keep(c), "currency": "USD", "amount": "1000.00", "cad": "1360.00"}])
    assert (found(w, "INVOICES")["state"], plan(w)["ready"]) == ("OK", True)
    assert done(w, "TAKE", seen=plan(w)["seen"])["papers"] == 5
    assert [lines(w, n) for n in range(2, 7)] == [
        [("Customers owe us", 339000, 0), ("Customers owe us", 0, 339000)], [("Customers owe us", 10000, 0), ("Customer deposits and credits", 0, 10000)], [("Customers owe us", 136000, 0), ("Customers owe us", 0, 136000)],
        [("We owe suppliers", 113000, 0), ("We owe suppliers", 0, 113000)], [("Supplier credits and money paid ahead", 5000, 0), ("We owe suppliers", 0, 5000)]]
    assert [balance(w, n) for n in ("Customers owe us", "Customer deposits and credits", "We owe suppliers", "Supplier credits and money paid ahead")] == [475000, -10000, -113000, 5000]
    r = papers(w)
    assert (r["S-101"]["source_id"], r["S-101"]["gst"], r["CN-9"]["kind"], r["CN-9"]["state"], r["D-5"]["currency"], r["D-5"]["open"], r["D-5"]["cad"]) == (src, "390.00", "CREDIT", "CREDIT", "USD", "1,000.00", "1,360.00")
    # the customer in the USA pays: the dollars are worth 1,380.00 on that day
    p = settle(w, "PAYMENT", {"customer": r["D-5"]["customer_id"], "day": "2026-06-10", "account": money(w, "US account"), "amount": "1000.00", "shares": given((r["D-5"], "1000.00"))})
    assert (p["exchange"], lines(w, p["entry_no"])) == ("20.00", [("US account", 138000, 0), ("Customers owe us", 0, 136000), ("Exchange differences", 0, 2000)])
    # the credit is paid back, and not more than it
    back = {"customer": r["CN-9"]["customer_id"], "day": "2026-06-12", "account": money(w)}
    assert faults(tell(w, "REFUND", {**back, "amount": "100.01"})) == {"amount": "On this day only 100.00 of the credit is there."}
    settle(w, "REFUND", {**back, "amount": "100.00"})
    assert balance(w, "Customer deposits and credits") == 0
    # the known invoice is written off: its GST/HST was reported in the earlier books and comes back
    o = settle(w, "WRITE_OFF", {"invoice": r["S-101"]["id"], "day": "2026-07-01", **OFF}, seen="CAD 3,390.00")
    assert lines(w, o["entry_no"]) == [("Bad debts", 300000, 0), ("HST", 39000, 0), ("Customers owe us", 0, 339000)] and balance(w, "Customers owe us") == 0


# 15.37, 15.38
def test_an_account_in_us_dollars_needs_its_own_amount(chg):
    w = firm(chg, "CHF", usd="500.00")
    begin(w)
    balances(w, of={"1010": "10000.00", "1020": "690.00", "2100": "-450.00", "3500": "-100.00", "3800": "-10140.00"})
    us = lambda: {k: v for k, v in plan(w)["banks"][2].items() if k in ("name", "state", "why", "books_minor", "cad_minor", "statement_minor", "difference_minor", "typed")}
    say = lambda amount, acct=w["usd"]: step(w, "ACCOUNTS", rows=[], foreign=[{"account_id": acct, "amount": amount}])
    assert us() == {"name": "US account", "state": "STOP", "why": "FOREIGN_MISSING", "cad_minor": 69000} and stops(w) == ["BANK"]
    assert faults(say("much")) == {"foreign_1": "Enter an amount from 0.00 to 999,999,999.99."} and say("1.00", w["bk"].acct)["field"] == "account_id"
    assert say("-500.00")["outcome"] == "RECORDED" and (us()["state"], us()["why"]) == ("STOP", "FOREIGN_VALUE")
    assert say("500.00")["outcome"] == "RECORDED" and us() == {"name": "US account", "state": "NOTE", "why": "NO_STATEMENT", "books_minor": 50000, "cad_minor": 69000, "typed": "500.00"}
    assert csv_import(w["bk"], w["usd"], DAY, "2026-01-31", [("2026-01-20", "WIRE IN", "100.00")], "500.00", "600.00")[1]["ok"]
    assert us()["state"] == "OK" and say("510.00")["outcome"] == "RECORDED" and (us()["why"], us()["difference_minor"], stops(w)) == ("DIFFERENCE", 1000, ["BANK 510.00 500.00"])
    # without an answer the first statement says it
    assert say("")["outcome"] == "RECORDED" and us() == {"name": "US account", "state": "OK", "books_minor": 50000, "cad_minor": 69000, "statement_minor": 50000}
    done(w, "TAKE", seen=plan(w)["seen"])
    assert w["inst"].sql("SELECT l.debit_minor, l.foreign_minor, l.currency, l.rate::text, l.rate_source FROM tfai_entry e JOIN tfai_entry_line l ON l.entry_id = e.id JOIN tfai_chart_account a ON a.id = l.account_id WHERE e.company_id = %s AND a.name = 'US account'", [w["bk"].cid]) == [(69000, 50000, "USD", "1.38000000", "OWN")]


# ---------------------------------------------------------------- 5. the change is taken back (R-269, F-507)
# 15.40
def test_the_change_can_be_taken_back_until_something_else_is_booked(chg):
    w = firm(chg, "CHG")
    inst = w["inst"]
    confirm(w, ready(w))  # the lines of January are confirmed before the books are opened: nothing is booked for them yet
    assert done(w, "TAKE", seen=plan(w)["seen"])["entry_no"] == 1
    # the daily run leaves the books alone on the day of the change
    run(inst, "TICK")
    assert count(w, "tfai_entry") == 4 and see(w)["taken"]["later"] == 0
    assert faults(step(w, "UNDO", reason="no")) == {"reason": "Enter the reason, at least 3 characters."} and step(w, "UNDO", reason="Wrong year", version_no=1)["code"] == "E-STATE-TRANSITION"
    assert done(w, "UNDO", reason="The trial balance was not the last one")["state"] == "UNDONE"
    assert [last(w, n)[1] for n in (1, 2, 3, 4)] == ["VOID"] * 4 and {a: balance(w, a) for a, *_ in OPENED} == dict.fromkeys((a for a, *_ in OPENED), 0) and source(w) == {LAST: "WAVE", "2026-12-31": "WAVE"}
    assert {x["state"] for x in web(w, "bill_list", side="INCOME", state="VOID")["rows"]} == {"VOID"} and papers(w) == {}
    r = see(w)
    assert (r["state"], r["undone"]["reason"], r["next_day"], r["books"]) == ("NONE", "The trial balance was not the last one", DAY, "WAVE") and "The change to own books from 2026-01-01 was taken back." in json.dumps(web(w, "log_list", limit=200))
    # the answers are still there: the same books can be opened at once
    begin(w)
    p = plan(w)
    assert p["ready"] and {q["key"]: (q["basis"], q["own"]) for q in p["rows"] if q["key"] in ("1500", "4000", "5200")} == {"1500": ("CHOSEN", "Computers"), "4000": ("CHOSEN", "Consulting revenue"), "5200": ("CHOSEN", "Office")}
    assert done(w, "TAKE", seen=p["seen"])["entry_no"] == 1 and last(w, 1)[1] == "POSTED" and lines(w, 1) == OPENED and {k: x["open"] for k, x in papers(w).items()} == {"S-101": "3,390.00", "S-102": "2,260.00"}
    # the day after, the daily run books the confirmed line: the change stays
    at(inst, NOW + timedelta(days=1))
    before = count(w, "tfai_entry")
    run(inst, "TICK")
    n, = [e for e, in inst.sql("SELECT DISTINCT entry_no FROM tfai_entry WHERE company_id = %s AND kind NOT IN ('OPENING')", [w["bk"].cid])]
    assert count(w, "tfai_entry") == before + 1 and see(w)["taken"]["later_nos"] == [n]
    x = step(w, "UNDO", reason="Too late")
    assert (x["code"], x["reason"], x["number"], x["items"]) == ("E-CHANGE-OVER", "BOOKED", 1, [n]) and last(w, 1)[1] == "POSTED" and source(w)["2026-12-31"] == "OWN"


# ---------------------------------------------------------------- 6. a new company (R-269, F-511)
# 15.41
def test_a_new_company_is_asked_for_its_shares_and_the_beginning_of_its_numbers(chg):
    w = firm(chg, "CHH", new=True)
    r = see(w)
    assert (r["state"], r["books"], r["next_day"], [(y["fiscal_year"], y.get("why")) for y in r["years"]]) == ("NONE", "NEW", DAY, [(2026, None)])
    begin(w, books="NEW")
    p = plan(w)
    assert (p["kind"], "trial" in p, p["rows"], p["papers"], p["ready"], stands(w)) == ("NEW", False, [], {}, True, {"BANK": "NOTE"}) and [b["name"] for b in p["banks"]] == ["Chequing", "Corporate card"]
    x = step(w, "ACCOUNTS", rows=[])
    assert (x["code"], x["field"]) == ("E-INPUT", "action")
    # an invoice was accepted before: its number has the beginning that the system chose, which stays
    src, *_ = sold(w, "Maple Market", "113.00", "2026-01-15", "M-1", tax="13.00", subtotal="100.00")
    press(w, src)
    kept = see(w)["series"]["INCOME"]
    assert kept["used"] is True
    new = lambda **v: step(w, "NEW", values={"shares": "100.00", "expense": "P", "income": kept["prefix"], **v})
    assert faults(new(shares="many", expense="1A", income="Zz")) == {"shares": "Enter an amount from 0.00 to 999,999,999.99.", "expense": "Enter a letter and up to 5 more letters or digits.", "income": f"Invoices have numbers with {kept['prefix']} already. It cannot change."}
    assert faults(new(shares="-1.00", expense=kept["prefix"].upper())) == {"shares": "Enter an amount from 0.00 to 999,999,999.99.", "income": "Choose two different beginnings."}
    assert new()["outcome"] == "RECORDED" and (plan(w)["shares_minor"], plan(w)["series"]) == (10000, {"expense": "P", "income": kept["prefix"]})
    x = done(w, "TAKE", seen=plan(w)["seen"])
    assert (x["entry_no"], x["papers"], lines(w, 1), source(w)) == (1, 0, [("Owner owes the company", 10000, 0), ("Common shares", 0, 10000)], {"2026-12-31": "OWN"})
    assert w["inst"].sql("SELECT tfai_invoice_prefix(%s, 'EXPENSE')", [w["bk"].cid]) == [("P",)]
    # without shares there is nothing to open, and the books are open all the same
    n = firm(chg, "CHI", new=True)
    begin(n, books="NEW")
    assert done(n, "NEW", values={"shares": "0.00", "expense": "Buy", "income": "Sell"})
    x = done(n, "TAKE", seen=plan(n)["seen"])
    assert ("entry_no" in x, count(n, "tfai_entry"), source(n), see(n)["taken"]["later"]) == (False, 0, {"2026-12-31": "OWN"}, 0)
    assert done(n, "UNDO", reason="Opened by mistake")["state"] == "UNDONE" and source(n) == {"2026-12-31": "WAVE"}


# ---------------------------------------------------------------- 7. who may do it (R-276)
# 15.37, 15.40, 16.25
def test_an_ai_prepares_and_a_person_takes_over(chg):
    w = firm(chg, "CHJ")
    ask = lambda **p: w["inst"].call(w["bk"].owner, "change_over_do", company_id=w["bk"].cid, **p)
    r = ask(action="START", first_day=DAY, books="WAVE")
    assert (r["outcome"], r["version_no"]) == ("RECORDED", 1) and ask(action="OPEN")["code"] == "E-INPUT"
    balances(w)
    assert ask(action="ACCOUNTS", version_no=1, rows=[{"key": k, "account": v} for k, v in three(w).items()])["version_no"] == 2
    for p in ({"action": "TAKE", "seen": plan(w)["seen"]}, {"action": "UNDO", "reason": "By the AI"}):
        assert ask(version_no=2, **p)["code"] == "E-USER-ACTION-REQUIRED"
    assert count(w, "tfai_entry") == 0


def test_the_user_of_a_cpa_reads_the_change_and_the_cpa_makes_it(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "chw")
    start = {"action": "START", "first_day": DAY, "books": "NEW"}
    assert by(w, "uma", "change_over_do", "K1", **start)["code"] == "E-AUTH-ROLE" and by(w, "uri", "change_over_do", "K1", **start)["code"] in ("E-AUTH-ROLE", "E-NOT-FOUND")
    assert by(w, "ada", "change_over_do", "K1", **start)["outcome"] == "RECORDED"
    r, c, o = (by(w, n, "change_over_get", "K1") for n in ("uma", "ada", "uri"))
    assert (r["may"], r["state"], c["may"], c["state"], o["code"]) == (False, "DRAFT", True, "DRAFT", "E-NOT-FOUND")
    assert ai(w, "ada", "change_over_do", "K1", action="TAKE", version_no=1, seen=c["plan"]["seen"])["code"] == "E-USER-ACTION-REQUIRED"
    assert by(w, "uma", "change_over_do", "K1", action="TAKE", version_no=1, seen=c["plan"]["seen"])["code"] == "E-AUTH-ROLE"
    assert by(w, "ada", "change_over_do", "K1", action="TAKE", version_no=1, seen=c["plan"]["seen"])["outcome"] == "BOOKED"
    assert by(w, "uma", "change_over_get", "K1")["state"] == "TAKEN"


# ---------------------------------------------------------------- 8. the reports of Wave as PDF (R-269)
# 15.37, 15.38
def test_the_reports_of_wave_from_the_folder_are_enough(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("change-wave"), "chv")
    clock(w, DECEMBER)
    first = "2026-06-01"
    rows = [(CASH, "5,891.50", ""), ("Accounts Receivable", "1,130.00", ""), (HST, "", "104.00"), (SHARES, "", "5,000.00"), (SALES, "", "2,130.00"), (OFFICE, "212.50", "")]
    co = wave_firm(w, "WA")
    n = {"inst": w["inst"], "bk": Named(co)}
    assert do(w, co, "change_over_do", action="START", first_day=first, books="WAVE")["outcome"] == "RECORDED"
    sid, _ = bring(w, co, "trial balance.pdf", pages(trial(co["legal"], rows, total=("7,234.00", "7,234.00"))))
    old, _ = bring(w, co, "aged receivables.pdf", [[["Aged Receivables"], [co["legal"]], ["As of May 31, 2026"], ["Customer", "Invoice Number", "Invoice Date", "Due Date", "Total"], ["Acme Industrial"],
                                                   ["", "INV-7", "2026-05-10", "2026-06-09", "1,130.00"], ["Total Acme Industrial", "", "", "", "1,130.00"], ["Total", "", "", "", "1,130.00"]]])
    p = plan(n)
    assert (p["trial"]["state"], p["trial"]["source_id"], p["trial"]["debit_minor"]) == ("READ", sid, 723400)
    assert {q["name"]: q.get("own") for q in p["rows"]} == {CASH: None, "Accounts Receivable": "Customers owe us", HST: "HST", SHARES: "Common shares", SALES: None, OFFICE: None}
    z = p["papers"]["INCOME"]
    assert (z["from"], z["source_id"], [tuple(q[k] for k in ("party", "number", "day", "due", "amount")) for q in z["rows"]]) == ("AGING", old, [("Acme Industrial", "INV-7", "2026-05-10", "2026-06-09", "1130.00")])
    choose(n, {CASH.lower(): acc(n, "Bank accounts in Canadian dollars"), SALES.lower(): acc(n, "Sales and services"), OFFICE.lower(): acc(n, "Office")})
    assert done(n, "TAKE", seen=plan(n)["seen"])["papers"] == 1
    assert lines(n, 1) == [("Bank accounts in Canadian dollars", 589150, 0), ("Customers owe us", 113000, 0), ("HST", 0, 10400), ("Common shares", 0, 500000), ("Retained earnings", 0, 191750)]
    # a trial balance of Wave whose sides differ was not used; its figures say why the change stops
    co = wave_firm(w, "WB")
    n = {"inst": w["inst"], "bk": Named(co)}
    bring(w, co, "trial balance.pdf", pages(trial(co["legal"], [r if r[0] != SALES else (SALES, "", "2,140.00") for r in rows], total=("7,234.00", "7,244.00"))))
    assert do(w, co, "change_over_do", action="START", first_day=first, books="WAVE")["outcome"] == "RECORDED"
    x = no(w, co, "change_over_do", action="ACCOUNTS", version_no=1, rows=[])
    assert (x["code"], x["reason"], x["state"]) == ("E-CHANGE-OVER", "TRIAL", "UNEQUAL") and stops(n) == ["TRIAL 7234.00 7244.00"]


class Named:
    """A company of the folder world under the names that the helpers above use."""

    def __init__(self, co):
        self.cid, self.owner = co["cid"], co["owner"]
