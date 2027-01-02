# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: one invented year from the change to own books to the draft of the T2 return (R-280; criterion 22.16). The company, the events of the year and
every expected figure stand in docs/design/TFAI_NEXT7_Invented_Year.md, worked out there by hand and apart from the program. Every step is done with the tools that the
pages use; nothing is written into the database in their place, and the tests follow each other like the days of the year. What differs from the plan is collected and
named together at the end of each part. Every name, number and amount is made up."""
from datetime import datetime, timezone

import pytest

from . import pictures
from .b19_world import Books
from .coa_seed import NO_CHART
from .test_bill_papers import acc, owed, read
from .test_book_accounts import check, one, turn
from .test_book_accounts import row as against
from .test_book_reports import ALL, ask, page, rows, table
from .test_book_reports import check as holds
from .test_change_over import (
    aging,
    begin,
    choose,
    done,
    found,
    papers,
    plan,
    source,
    stands,
)
from .test_dividends import accepted, declared
from .test_dividends import one as dividend
from .test_invoice_review import press
from .test_ledger_book import bank, sides
from .test_match_invoices import confirm as pressed
from .test_match_invoices import lst as press_list
from .test_match_invoices import pick
from .test_match_invoices import rows as groups
from .test_owed_entries import drafted, filed, nets
from .test_papers import c
from .test_payroll_fiscal import STAFF
from .test_sale_papers import HOME, act, invoice, leave, row, sale, seen
from .test_settle_papers import (
    OFF,
    balance,
    confirm,
    given,
    last,
    money,
    offers,
    settle,
    stand,
)
from .test_t2_draft import EASY, draft, steps
from .test_trade_records import add
from .test_transactions import STAFF_OWNER, enter, out, part, use
from .test_wp01_settings import TAX, Y2025, Y2026, account, fiscal, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp13_invoices import web
from .test_wp14_payroll import approve, do
from .test_wp14_payroll import status as payroll
from .test_wp15_registers import made, paper, put
from .test_wp18_gst import lines as boxes
from .test_year_end import plan as year_end
from .test_year_end import press as book_year_end

LAST, CUT = "2025-12-31", "2026-12-31"
Y2027 = {"F-052": "2027-01-01", "F-053": "2027-12-31", "F-054": "REGULAR", "F-056": "OPEN"}
CEDAR, PRAIRIE, LAKESIDE, GRANITE, MAPLE = "Cedar Design Ltd", "Prairie Foods Ltd", "Lakeside Media Inc.", "Granite Paper", "Maple Works"
OWES, DEBTS, DEPOSITS, HST, HELD, FX = "Customers owe us", "We owe suppliers", "Customer deposits and credits", "HST", "Payroll deductions owed", "Exchange differences"
# the trial balance of the earlier program on the last day of 2025: code, name, amount, debit positive; both sides have 42,265.00
BEFORE = [("1010", "Chequing", "20000.00"), ("1020", "US account", "1370.00"), ("1200", "Accounts receivable", "2260.00"), ("2000", "Accounts payable", "-565.00"), ("2100", "Corporate card", "-300.00"), ("2210", "GST/HST", "-1300.00"),
          ("3500", "Common shares", "-100.00"), ("3800", "Retained earnings", "-10000.00"), ("4000", "Consulting revenue", "-30000.00"), ("5200", "Office supplies", "17055.81"), ("5950", "Income tax", "1579.19")]
PAY = {"frequency": "MONTHLY"}


class Seen:
    """What the program shows against the plan: every difference is kept, and the part fails at its end with all of them."""

    def __init__(self):
        self.off = []

    def __call__(self, what, got, want):
        if got != want:
            self.off.append(f"{what}\n    shown: {got!r}\n    plan:  {want!r}")

    def table(self, what, got, want):
        """Two tables, row by row: only the rows that differ are named."""
        self(what + ", rows that the plan does not have", [r for r in got if r not in want], [])
        self(what + ", rows that are missing", [r for r in want if r not in got], [])
        if sorted(got) == sorted(want):
            self(what + ", order of the rows", got, want)

    def done(self):
        assert not self.off, f"{len(self.off)} differences\n" + "\n".join(self.off)


def chapter(f):
    """A part of the year. When a step cannot be done, the parts after it name that one and fail without trying; what differed before it is named with it."""
    def one_part(byr):
        if byr.get("stopped"):
            pytest.fail(f"not reached: {byr['stopped']} did not come to its end", pytrace=False)
        see = Seen()
        try:
            f(byr, see)
        except Exception as e:
            byr["stopped"] = f.__name__
            e.add_note("\n".join(["before it:", *see.off]))
            raise
        see.done()
    one_part.__name__, one_part.__doc__ = f.__name__, f.__doc__
    return one_part


def go(w, day):
    """The clock goes on to this day, 15:00 UTC."""
    at(w["inst"], datetime.fromisoformat(day).replace(hour=15, tzinfo=timezone.utc))


def booked(w, no):
    """The lines of an entry: account, debit, credit."""
    return [x[:3] for x in last(w, no)[2]]


def settings(w, change):
    """One more version of the settings, as their page sends and confirms it."""
    now = web(w, "settings_get")["accepted"]
    v = web(w, "settings_submit", base_version_no=now["version_no"], unresolved=[], content=change(dict(now["content"])))["settings"]
    web(w, "settings_confirm", version_no=v["version_no"], content_sha256=v["content_sha256"])


def statement(w, account, start, end, lines, opening, closing):
    """A statement of the card or of the account in US dollars, with the balances that are printed on it."""
    _, st = csv_import(w["bk"], account, start, end, lines, opening, closing)
    assert st["ok"], st
    return st


def chequing(w, start, end, opening, closing, *lines):
    return bank(w, start, end, [(f"2026-{d}", says, amount) for d, says, amount in lines], opening, closing)


def taken(w, see, st, **marks):
    """All waiting lines are confirmed with the offers of the plan. marks: the words of a bank line, with _ for a blank, and the first letter of the offer that belongs to it: I an invoice, B a bill, P a payment that is
    recorded already, T an entry by hand or the other side of a transfer, W wages, R payroll deductions, G GST/HST, D a dividend."""
    got = offers(w, st)
    see("offers beside the bank lines", {k: v["code"][0] for k, v in got.items()}, marks)
    confirm(w, st, *got)


def quarter(w, see, end, want, *, file=None, **p):
    """The return of a quarter: its boxes 101, 103, 104, 106, 107 and 109, and what a person records after filing it outside."""
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    g = web(w, "gst_prepare", period_end=end)
    see(f"GST/HST return to {end}", boxes(g, "101", "103", "104", "106", "107", "109"), tuple(c(x) for x in want))
    if file:
        filed(w, end, day=file, **p)
        web(w, "calendar_update")
        see(f"deadline of the return to {end}", [d["state"] for d in deadlines(w, "GST-RETURN") if d["to"] == end], ["DONE"])


def deadlines(w, rule=None):
    """The deadlines of the calendar, of one rule or all, without the lines that say why a rule does not apply."""
    return [d for d in web(w, "calendar_list", all=True)["deadlines"] if rule in (None, d["rule"]) and d["state"] != "NOT_APPLICABLE"]


@pytest.fixture(scope="module")
def byr(tmp_path_factory, bootstrapped):
    """Birch Test Inc. on 5 January 2026: registered for the GST/HST with quarterly returns, no payroll yet; an account with 20,000.00, one with 1,000.00 US dollars and a card with 300.00 owed."""
    w = made(tmp_path_factory, "byr", ledger=False, accept=False)
    inst = w["inst"]
    inst.as_delivered()
    go(w, "2026-01-05")
    inst.bank_rates(("USD", LAST, "1.37"))
    bk = Books(inst, "BIRCH")
    NO_CHART.add(bk.cid)  # no chart of an outside ledger is brought in
    n = {"inst": inst, "bk": bk, "name": "CO-BIRCH Synthetic", "card": new_account(bk, "5511", kind="CARD", name="Corporate card"), "usd": new_account(bk, "7777", currency="USD", name="US account")}
    opened = {bk.acct: ("4321", {"F-066": "20000.00"}), n["card"]: ("5511", {"F-066": "300.00"}), n["usd"]: ("7777", {"F-063": "USD", "F-066": "1000.00"})}
    p = profile(**{"F-010": n["name"]})
    tax = {**{k: v for k, v in TAX.items() if k != "F-042"}, "F-033": "12944.19", "F-035": "NONE", "F-038": max(TAX["F-038"], p["F-016"]), "F-041": False}
    settings(n, lambda s: {**s, "profile": p, "fiscal": fiscal(), "tax": tax, "accounts": [{**account(a["account_id"], last4=opened[a["account_id"]][0]), **a, "F-067": "QUARTERLY", **opened[a["account_id"]][1]} for a in s["accounts"]]})
    web(n, "invoice_series_set", expense="P", income="Tam")
    return n


# ---------------------------------------------------------------- 1. the change to own books on 1 January (section 2 of the plan)
# 22.16
@chapter
def test_january_begins_with_the_change_to_own_books(w, see):
    w["cedar"] = add(w, "CUSTOMER", CEDAR, **HOME)
    w["prairie"] = add(w, "CUSTOMER", PRAIRIE, **{**HOME, "bill_province": "AB", "bill_city": "Calgary", "bill_postal": "T2P 1J9", "taxes": ["GST"]})
    w["lakeside"] = add(w, "CUSTOMER", LAKESIDE, **{**HOME, "bill_country": "US", "bill_province": "New York", "bill_city": "New York", "bill_postal": "10001", "currency": "USD", "taxes": ["GST_ZERO"]})
    w["granite"], w["maple"], w["harbour"] = (add(w, "SUPPLIER", n) for n in (GRANITE, MAPLE, "Harbour Insurance"))
    begin(w)
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{code},{name},{','.join(sides(a))}\n" for code, name, a in BEFORE) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), "trial balance 2025.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=LAST, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert r["ok"], r
    aging(w, "AR_AGING", [(CEDAR, "S-90", "2025-12-15", "2026-01-14", "2260.00")])
    aging(w, "AP_AGING", [(GRANITE, "B-88", "2025-12-10", "2026-01-09", "565.00")])
    choose(w, {"4000": acc(w, "Sales and services"), "5200": acc(w, "Office")})
    done(w, "ACCOUNTS", rows=[], foreign=[{"account_id": w["usd"], "amount": "1000.00"}])
    see("the checks before the change", {k: v for k, v in stands(w).items() if v == "STOP"}, {})
    if "STOP" in stands(w).values():
        see("what stops it", [found(w, k) for k, v in stands(w).items() if v == "STOP"], [])
        see.done()
    a = done(w, "TAKE", seen=plan(w)["seen"])
    see("the change", (a["state"], a["entry_no"], a["papers"], a["first_day"]), ("TAKEN", 1, 2, "2026-01-01"))
    see("the opening entry", sorted(booked(w, 1)), sorted([("Chequing", 2000000, 0), ("US account", 137000, 0), (OWES, 226000, 0), (DEBTS, 0, 56500), ("Corporate card", 0, 30000), (HST, 0, 130000), ("Common shares", 0, 10000), ("Retained earnings", 0, 2136500)]))
    see("who keeps the books", source(w), {LAST: "WAVE", CUT: "OWN"})
    see("the open papers", [(x["number"], x["state"], x["open"]) for side in ("INCOME", "EXPENSE") for x in papers(w, side).values()], [("S-90", "OPEN", "2,260.00"), ("B-88", "OPEN", "565.00")])
    # the calendar names what is still to be done for 2025
    web(w, "calendar_update")
    see("deadlines of 2025", {d["rule"]: (d["due"], d["state"]) for d in deadlines(w) if d["to"] == LAST}, {"GST-RETURN": ("2026-01-31", "OPEN"), "T2-BALANCE": ("2026-03-31", "OPEN"), "T2-RETURN": ("2026-06-30", "OPEN")})


# ---------------------------------------------------------------- 2. the first quarter (section 3 of the plan)
@chapter
def test_the_first_quarter(w, see):
    # a quote becomes an invoice
    go(w, "2026-01-08")
    q = leave(w, sale(w, "QUOTE", customer=w["cedar"]["id"], title="Studio design", lines=[row("Studio design", "4000.00")]))
    see("the quote", (q["number"], q["state"], q["total"]), ("Q-Y26-0001", "OPEN", "4,520.00"))
    go(w, "2026-01-15")
    see("the quote is accepted", act(w, q, "ACCEPT", note="By telephone")["record"]["state"], "ACCEPTED")
    go(w, "2026-01-20")
    w["i1"] = leave(w, act(w, q, "CONVERT")["record"])
    see("invoice 1", (w["i1"]["number"], w["i1"]["date"], w["i1"]["total"], booked(w, seen(w, w["i1"])["entry_no"])), ("Tam-Y26-0001", "2026-01-20", "4,520.00", [(OWES, 452000, 0), ("Sales and services", 0, 400000), (HST, 0, 52000)]))
    # the last return of the year before was filed outside
    go(w, "2026-01-28")
    filed(w, LAST, day="2026-01-28", amount="1300.00", outside=True)
    web(w, "calendar_update")
    see("deadline of the return of 2025", [d["state"] for d in deadlines(w, "GST-RETURN") if d["to"] == LAST], ["DONE"])
    go(w, "2026-02-02")
    enter(w, "OUT", out(w, "2026-02-02", "1200.00", part(w, "Insurance", **{"from": "2026-02-01", "to": "2027-01-31"}), party=w["harbour"]["id"], what="Insurance of the business for twelve months", files=[str(paper(w, "policy.pdf"))]))
    go(w, "2026-02-10")
    w["i2"] = leave(w, invoice(w, w["prairie"], row("Packaging design", "2000.00"), date="2026-02-10"))
    see("invoice 2", (w["i2"]["total"], booked(w, seen(w, w["i2"])["entry_no"])), ("2,100.00", [(OWES, 210000, 0), ("Sales and services", 0, 200000), (HST, 0, 10000)]))
    go(w, "2026-02-16")
    settle(w, "PAYMENT", {"customer": w["cedar"]["id"], "day": "2026-02-16", "account": money(w), "amount": "2520.00", "method": "ETRANSFER", "shares": given((w["i1"], "2520.00"))})
    see("a part of invoice 1 is paid", stand(w, w["i1"]), ("PARTLY_PAID", "2,000.00"))
    go(w, "2026-03-05")
    r = settle(w, "PAYMENT", {"customer": w["prairie"]["id"], "day": "2026-03-05", "account": money(w), "amount": "2200.00", "shares": given((w["i2"], "2100.00"))})
    see("invoice 2 is paid with 100.00 too much", (stand(w, w["i2"]), r.get("rest"), balance(w, DEPOSITS)), (("PAID", "0.00"), "100.00", -10000))
    # two papers of the card, its statement, one press
    go(w, "2026-04-02")
    src, _ = read(w, "Summit Computers", "2260.00", "2026-03-12", "SC-10", "Computers", net="2000.00", tax="260.00", due_date="2026-04-11", lines=[("Laptop computer", "2000.00")])
    b = press(w, src, asset={"class": "50", "in_service": "2026-03-14", "name": "Laptop computer"})["bill"]
    see("the bill of the computer", booked(w, b["entry_no"]), [("Computers", 200000, 0), (HST, 26000, 0), (DEBTS, 0, 226000)])
    read(w, "Delta Software", "226.00", "2026-03-20", "DS-7", "Computer costs", net="200.00", tax="26.00")
    st = statement(w, w["card"], "2026-01-01", "2026-03-31", [("2026-01-20", "PAYMENT RECEIVED", "300.00"), ("2026-02-20", "STATIONERY CORNER 12", "-113.00"), ("2026-03-14", "SUMMIT COMPUTERS SC-10", "-2260.00"), ("2026-03-20", "DELTA SOFTWARE DS-7", "-226.00")], "300.00", "2599.00")
    r = press_list(w, 2026)
    see("what one press finds", ("Delta Software" in groups(r, "MATCHED"), "STATIONERY CORNER 12" in groups(r, "LINE")), (True, True))
    office = next(a["account"] for a in r["accounts"]["EXPENSE"] if (a.get("name") or a["account"]) == "Office")  # the list offers an account of before by its former name
    a = pressed(w, pick(groups(r, "MATCHED")["Delta Software"]), pick(groups(r, "LINE")["STATIONERY CORNER 12"], account=office, note="Cash register without a receipt"), year=2026)
    see("one press books both", (a["outcome"], a["confirmed"], a["left"]), ("RECORDED", 2, []))
    taken(w, see, st, **{"SUMMIT COMPUTERS SC-10": "B"})
    st = chequing(w, "2026-01-01", "2026-03-31", "20000.00", "25585.00", ("01-12", "CEDAR DESIGN LTD S-90", "2260.00"), ("01-15", "GRANITE PAPER B-88", "-565.00"), ("01-20", "CARD PAYMENT JAN", "-300.00"), ("01-30", "RECEIVER GENERAL GST34 JAN", "-1300.00"),
                  ("02-02", "HARBOUR INSURANCE", "-1200.00"), ("02-16", "E-TRANSFER CEDAR DESIGN", "2520.00"), ("03-05", "PRAIRIE FOODS LTD MAR", "2200.00"), ("03-10", "CEDAR DESIGN LTD MAR", "2000.00"), ("03-31", "MONTHLY FEE Q1", "-30.00"))
    taken(w, see, st, **{"CEDAR DESIGN LTD S-90": "B", "GRANITE PAPER B-88": "B", "CARD PAYMENT JAN": "T", "RECEIVER GENERAL GST34 JAN": "G", "HARBOUR INSURANCE": "T", "E-TRANSFER CEDAR DESIGN": "P", "PRAIRIE FOODS LTD MAR": "P", "CEDAR DESIGN LTD MAR": "I"})
    use(w, "MONTHLY FEE Q1", part(w, "Bank fees and interest"))
    see("the papers of 2025 are settled", [papers(w, "INCOME")["S-90"]["state"], papers(w, "EXPENSE")["B-88"]["state"], stand(w, w["i1"])], ["PAID", "PAID", ("PAID", "0.00")])
    see("the quarter", {k: balance(w, k) for k in ("Chequing", "Corporate card", OWES, DEBTS, HST, DEPOSITS, "To be clarified")}, {"Chequing": 2558500, "Corporate card": -259900, OWES: 0, DEBTS: 0, HST: -33400, DEPOSITS: -10000, "To be clarified": 0})
    see("the books against the statement", (against(w)["state"], against(w, "Corporate card")["state"]), ("OK", "OK"))
    go(w, "2026-04-28")
    quarter(w, see, "2026-03-31", ("6000", "620", "0", "286", "0", "334"), file="2026-04-28")
    for rule, day in (("T2-BALANCE", "2025-12-20"), ("T2-RETURN", "2026-03-20")):  # the return of 2025 and its tax were settled outside
        d = next(d for d in deadlines(w, rule) if d["to"] == LAST)
        web(w, "calendar_mark", deadline_id=d["id"], done=True, day=day)


# ---------------------------------------------------------------- 3. the second quarter (section 4 of the plan)
@chapter
def test_the_second_quarter(w, see):
    w["inst"].bank_rates(("USD", "2026-04-14", "1.38"))
    # the clock stands on 28 April; an invoice of 14 April is written late, with its own date and the rate of that day
    i3 = leave(w, invoice(w, w["lakeside"], row("Website", "3000.00"), date="2026-04-14"))
    see("invoice 3 in US dollars", (i3["total"], booked(w, seen(w, i3)["entry_no"])), ("3,000.00", [(OWES, 414000, 0), ("Sales and services", 0, 414000)]))
    go(w, "2026-05-05")
    i4 = leave(w, invoice(w, w["cedar"], row("Drawings", "1000.00"), date="2026-05-05"))
    go(w, "2026-05-10")
    hand = owed(w, w["maple"], "1500.00", "2026-05-10", "Subcontractors")
    see("a bill whose paper will follow", (booked(w, hand["entry_no"]), hand.get("missing")), ([("Subcontractors", 150000, 0), (DEBTS, 0, 150000)], True))
    go(w, "2026-05-20")
    n = act(w, i4, "CREDIT", reason="Two drawings were not needed", amount="226.00", day="2026-05-20")["record"]
    see("the credit note", (n["total"], booked(w, seen(w, n)["entry_no"]), stand(w, i4)[1]), ("226.00", [(OWES, 0, 22600), ("Sales and services", 20000, 0), (HST, 2600, 0)], "904.00"))
    go(w, "2026-06-12")
    i5 = leave(w, invoice(w, w["prairie"], row("Labels", "400.00"), date="2026-06-12"))
    settle(w, "CREDIT_USE", {"customer": w["prairie"]["id"], "day": "2026-06-12", "currency": "CAD", "shares": given((i5, "100.00"))})
    see("the credit of March is used", (stand(w, i5)[1], balance(w, DEPOSITS)), ("320.00", 0))
    # the statements of the quarter
    go(w, "2026-07-03")
    w["inst"].bank_rates(("USD", "2026-05-14", "1.36"), ("USD", "2026-06-15", "1.37"))
    taken(w, see, statement(w, w["card"], "2026-04-01", "2026-06-30", [("2026-04-10", "PAYMENT RECEIVED APR", "2599.00")], "2599.00", "0.00"))
    src, _ = read(w, "Reno Hosting Inc.", "500.00", "2026-06-15", "RH-5", "Computer costs", currency="USD", due_date="2026-06-15", lines=[("Hosting for one year", "500.00")])
    b = press(w, src)["bill"]
    see("a bill in US dollars", booked(w, b["entry_no"]), [("Computer costs", 68500, 0), (DEBTS, 0, 68500)])
    st = statement(w, w["usd"], "2026-01-01", "2026-06-30", [("2026-05-14", "WIRE LAKESIDE MEDIA", "3000.00"), ("2026-06-15", "RENO HOSTING RH-5", "-500.00")], "1000.00", "3500.00")
    taken(w, see, st, **{"WIRE LAKESIDE MEDIA": "I", "RENO HOSTING RH-5": "B"})
    see("the US dollars in the books", (balance(w, "US account"), balance(w, FX), stand(w, i3)), (476500, 6000, ("PAID", "0.00")))
    st = chequing(w, "2026-04-01", "2026-06-30", "25585.00", "22346.00", ("04-10", "CARD PAYMENT APR", "-2599.00"), ("04-30", "RECEIVER GENERAL GST34 APR", "-334.00"), ("06-08", "MAPLE WORKS", "-1500.00"), ("06-10", "CEDAR DESIGN LTD JUN", "904.00"),
                  ("06-25", "PRAIRIE FOODS LTD JUN", "320.00"), ("06-30", "MONTHLY FEE Q2", "-30.00"))
    taken(w, see, st, **{"CARD PAYMENT APR": "T", "RECEIVER GENERAL GST34 APR": "G", "MAPLE WORKS": "B", "CEDAR DESIGN LTD JUN": "I", "PRAIRIE FOODS LTD JUN": "I"})
    use(w, "MONTHLY FEE Q2", part(w, "Bank fees and interest"))
    # the paper comes after the payment
    src, _ = read(w, MAPLE, "1500.00", "2026-05-10", "MW-3", "Subcontractors", due_date="2026-06-09", lines=[("Framing", "1500.00")])
    b = press(w, src)["bill"]
    see("the paper joins its bill", (b.get("joined"), b.get("id"), b.get("number")), (True, hand["id"], "MW-3"))
    see("the quarter", {k: balance(w, k) for k in ("Chequing", "Corporate card", OWES, DEBTS, HST, DEPOSITS, "To be clarified")}, {"Chequing": 2234600, "Corporate card": 0, OWES: 0, DEBTS: 0, HST: -12400, DEPOSITS: 0, "To be clarified": 0})
    see("the books against the statement", [against(w, x)["state"] for x in ("Chequing", "Corporate card", "US account")], ["OK", "OK", "OK"])
    go(w, "2026-07-08")
    w["i6"] = leave(w, invoice(w, w["cedar"], row("Advice", "600.00"), date="2026-07-08"))
    go(w, "2026-07-28")
    quarter(w, see, "2026-06-30", ("5340", "124", "0", "0", "0", "124"), file="2026-07-28")


# ---------------------------------------------------------------- 4. the third quarter (section 5 of the plan)
@chapter
def test_the_third_quarter(w, see):
    go(w, "2026-10-01")
    settings(w, lambda s: {**s, "tax": {**s["tax"], "F-041": True, "F-042": "RP0001"}})
    web(w, "calendar_update")
    see("slips of pay are due for 2026 only", [(d["due"], d["state"]) for d in deadlines(w, "T4")], [("2027-02-28", "OPEN")])  # no pay of 2025: its day, 2026-02-28, is not opened again
    w["co"] = {"owner": w["bk"].owner, "cid": w["bk"].cid}
    for name, rate in (("Synthetic One", "1200.00"), ("Synthetic Two", "1500.00")):
        do(w, w["co"], "employee_set", **{**STAFF, "name": name, "start_date": "2026-10-01", "effective_from": "2026-10-01", "rate": rate})
    do(w, w["co"], "payroll_rates_confirm", pack="T4127-123")
    go(w, "2026-10-02")
    read(w, "Quay Rentals", "1130.00", "2026-08-10", "QR-8", "Rent", net="1000.00", tax="130.00", due_date="2026-08-10", lines=[("Rent of a studio in August", "1000.00")])
    st = chequing(w, "2026-07-01", "2026-09-30", "22346.00", "21062.00", ("07-31", "RECEIVER GENERAL GST34 JUL", "-124.00"), ("08-10", "QUAY RENTALS QR-8", "-1130.00"), ("09-30", "MONTHLY FEE Q3", "-30.00"))
    a = pressed(w, pick(groups(press_list(w, 2026), "MATCHED")["Quay Rentals"]), year=2026)
    see("one press books the rent", (a["outcome"], a["confirmed"]), ("RECORDED", 1))
    taken(w, see, st, **{"RECEIVER GENERAL GST34 JUL": "G"})
    use(w, "MONTHLY FEE Q3", part(w, "Bank fees and interest"))
    statement(w, w["card"], "2026-07-01", "2026-09-30", [], "0.00", "0.00")
    see("the quarter", {k: balance(w, k) for k in ("Chequing", "Corporate card", OWES, DEBTS, HST, "To be clarified")}, {"Chequing": 2106200, "Corporate card": 0, OWES: 67800, DEBTS: 0, HST: 5200, "To be clarified": 0})
    see("the books against the statement", against(w)["state"], "OK")
    go(w, "2026-10-28")
    quarter(w, see, "2026-09-30", ("600", "78", "0", "130", "0", "-52"), file="2026-10-28")


# ---------------------------------------------------------------- 5. the fourth quarter (section 6 of the plan)
def run(w, see, month, last_day):
    """The pay of a month: two salaries with 4 percent vacation pay in every pay; no income tax is held back from either."""
    period = drafted(w, {**PAY, "start_date": f"2026-{month}-01", "end_date": last_day, "pay_date": last_day})
    see(f"net pay of {last_day}", nets(w, period), [117076, 145910])
    a = approve(w, w["co"], period)
    see(f"the entry of {last_day}", booked(w, a["entry_no"]), [("Wages", 280800, 0), ("Benefits", 19645, 0), (HELD, 0, 37459), ("Wages owed", 0, 262986)])


@chapter
def test_the_fourth_quarter(w, see):
    go(w, "2026-11-02")
    run(w, see, "10", "2026-10-31")
    go(w, "2026-11-10")
    i7 = leave(w, invoice(w, w["cedar"], row("Exhibition stand", "10000.00"), date="2026-11-10"))
    go(w, "2026-12-01")
    run(w, see, "11", "2026-11-30")
    st = chequing(w, "2026-10-01", "2026-11-30", "21062.00", "15479.69", ("10-30", "PAY SYNTHETIC ONE", "-1170.76"), ("10-30", "PAY SYNTHETIC TWO", "-1459.10"), ("11-16", "RECEIVER GENERAL PAYROLL NOV", "-374.59"), ("11-20", "CANADA GST/HST REFUND", "52.00"),
                  ("11-30", "PAYROLL NOVEMBER", "-2629.86"))
    taken(w, see, st, **{"PAY SYNTHETIC ONE": "W", "PAY SYNTHETIC TWO": "W", "RECEIVER GENERAL PAYROLL NOV": "R", "CANADA GST/HST REFUND": "G", "PAYROLL NOVEMBER": "W"})
    see("two months of pay", {k: balance(w, k) for k in ("Chequing", "Wages owed", HELD, HST)}, {"Chequing": 1547969, "Wages owed": 0, HELD: -37459, HST: -130000})
    # the dividend
    go(w, "2026-12-10")
    put(w, "SHAREHOLDER", name="Robin Birch", relation="SHAREHOLDER", account=STAFF_OWNER, shares="100 Common")
    w["dividend"] = declared(w, accepted(w, "5000.00", pay_day="2026-12-18", designation="NOT_ELIGIBLE"), day="2026-12-10")
    see("the dividend", booked(w, w["dividend"]["entry_no"]), [("Dividends", 500000, 0), ("Dividends declared, not yet paid", 0, 500000)])
    # invoice 6 will not be paid
    go(w, "2026-12-15")
    r = settle(w, "WRITE_OFF", {"invoice": w["i6"]["id"], "day": "2026-12-15", **OFF}, seen="CAD 678.00")
    see("the write-off", (stand(w, w["i6"])[0], booked(w, r["entry_no"])), ("WRITTEN_OFF", [("Bad debts", 60000, 0), (HST, 7800, 0), (OWES, 0, 67800)]))
    # January 2027: the next year is there, and the rest of the statements
    go(w, "2027-01-04")
    settings(w, lambda s: {**s, "fiscal": fiscal(periods=(Y2025, Y2026, Y2027))})
    see("the next year is kept here too", source(w).get("2027-12-31"), "OWN")
    run(w, see, "12", "2026-12-31")
    go(w, "2027-01-05")
    w["inst"].bank_rates(("USD", CUT, "1.40"))
    st = chequing(w, "2026-12-01", CUT, "15479.69", "18745.24", ("12-04", "CEDAR DESIGN LTD DEC", "11300.00"), ("12-15", "RECEIVER GENERAL PAYROLL DEC", "-374.59"), ("12-18", "TRANSFER ROBIN BIRCH", "-5000.00"), ("12-31", "PAYROLL DECEMBER", "-2629.86"),
                  ("12-31", "MONTHLY FEE Q4", "-30.00"))
    taken(w, see, st, **{"CEDAR DESIGN LTD DEC": "I", "RECEIVER GENERAL PAYROLL DEC": "R", "TRANSFER ROBIN BIRCH": "D", "PAYROLL DECEMBER": "W"})
    use(w, "MONTHLY FEE Q4", part(w, "Bank fees and interest"))
    see("invoice 7 and the dividend are paid", (stand(w, i7), dividend(w, w["dividend"])["stage"]), (("PAID", "0.00"), "VERIFIED"))
    statement(w, w["card"], "2026-10-01", CUT, [("2026-12-20", "CITY PARKING", "-45.20")], "0.00", "45.20")
    a = pressed(w, pick(groups(press_list(w, 2026), "LINE")["CITY PARKING"], account="Travel", note="Parking meter"), year=2026)
    see("a purchase without an invoice", (a["outcome"], a["confirmed"]), ("RECORDED", 1))
    statement(w, w["usd"], "2026-07-01", CUT, [], "3500.00", "3500.00")
    see("what is owed to the CRA for the pay", [(x["period_from"], x["due_amount"], x["difference"]) for x in payroll(w, w["co"], year=2026)["remittances"] if x["period_from"] >= "2026-10-01"],
        [("2026-10-01", "374.59", "0.00"), ("2026-11-01", "374.59", "0.00"), ("2026-12-01", "374.59", "374.59")])
    see("the quarter", {k: balance(w, k) for k in ("Chequing", "Corporate card", "US account", OWES, DEBTS, HST, HELD, "Wages owed", "Dividends declared, not yet paid", "To be clarified")},
        {"Chequing": 1874524, "Corporate card": -4520, "US account": 476500, OWES: 0, DEBTS: 0, HST: -122200, HELD: -37459, "Wages owed": 0, "Dividends declared, not yet paid": 0, "To be clarified": 0})
    quarter(w, see, CUT, ("10000", "1300", "0", "0", "78", "1222"))


# ---------------------------------------------------------------- 6. the year-end and the income tax (section 7 of the plan)
@chapter
def test_the_year_end_and_the_income_tax(w, see):
    go(w, "2027-01-08")
    p = year_end(w)
    see("the year-end entries", sorted((x["what"], x["amount_minor"], [(z["account"]["name"], z.get("debit_minor", 0), z.get("credit_minor", 0)) for z in x["lines"]], x["state"]) for x in p["rows"]),
        [("BANK", 13500, [("US account", 13500, 0), (FX, 0, 13500)], "NEW"), ("PREPAID", 10000, [("Prepaid expenses", 10000, 0), ("Insurance", 0, 10000)], "NEW")])
    see("they are booked", book_year_end(w)["outcome"], "BOOKED")
    see("nothing of the year-end is left", [(x["what"], x["state"]) for x in sorted(year_end(w)["rows"], key=lambda x: x["what"])], [("BANK", "SAME"), ("PREPAID", "SAME")])
    see("the US account gets its code", turn(w, "CHANGE", one(w, "US account"), values={"code": "1003"}, reason="Code of an account in another currency").get("outcome"), "RECORDED")
    aje = {"action": "ENTER", "kind": "BOOK", "entry_date": CUT}
    a = web(w, "cpa_adjustment_record", **aje, reference="AJE 1", description="Depreciation of the computer", lines=[{"account": "Depreciation", "debit": "500.00"}, {"account": "Computers, depreciation to date", "credit": "500.00"}])
    see("depreciation", booked(w, a["entry_no"]), [("Depreciation", 50000, 0), ("Computers, depreciation to date", 0, 50000)])
    # what the register has to know for the return
    put(w, "TAX_YEAR", year_end=CUT, **EASY)
    for kind in ("GRIP", "ERDTOH", "NERDTOH"):
        put(w, "TAX_BALANCE", type=kind, day=LAST, amount="0.00", status="CONFIRMED_BY_CPA")
    put(w, "CCA_CLASS", **{"class": "50", "year_end": CUT, "opening": "0.00", "basis": "FILED_RETURN"})
    tax = {"300": "5638.45", "400": "5638.45", "430": "1071.31", "550": "2142.61", "608": "-563.85", "700": "507.45", "712": "0", "270": "648.42", "402": "-496.42", "760": "152.00", "770": "659.45", "784": "0", "840": "0"}
    got = steps(w, 2026)
    see("the income tax", {k: got.get(k) for k in tax}, {k: c(v) for k, v in tax.items()})
    a = web(w, "cpa_adjustment_record", **aje, reference="AJE 2", description="Income tax of the year", lines=[{"account": "Income tax", "debit": "659.45"}, {"account": "Income tax owed", "credit": "659.45"}])
    see("the income tax is booked", booked(w, a["entry_no"]), [("Income tax", 65945, 0), ("Income tax owed", 0, 65945)])
    got = steps(w, 2026)
    see("its entry does not change the tax", {k: got.get(k) for k in ("300", "770")}, {"300": 563845, "770": 65945})


# ---------------------------------------------------------------- 7. the reports of the year (section 8 of the plan)
PROFIT = """
H |      | Income                   |           |
  | 8000 | Sales and services       | 21,940.00 | 99.7
  | 8231 | Exchange differences     |     75.00 | 0.3
S |      | Income                   | 22,015.00 | 100.0
S |      | Cost of sales            |      0.00 | 0.0
S |      | Gross profit             | 22,015.00 | 100.0
H |      | Costs                    |           |
  | 8590 | Bad debts                |    600.00 | 2.7
  | 8620 | Benefits                 |    589.35 | 2.7
  | 8670 | Depreciation             |    500.00 | 2.3
  | 8690 | Insurance                |  1,100.00 | 5.0
  | 8710 | Bank fees and interest   |    120.00 | 0.5
  | 8810 | Office                   |    113.00 | 0.5
  | 8910 | Rent                     |  1,000.00 | 4.5
  | 9060 | Wages                    |  8,424.00 | 38.3
  | 9110 | Subcontractors           |  1,500.00 | 6.8
  | 9150 | Computer costs           |    885.00 | 4.0
  | 9200 | Travel                   |     45.20 | 0.2
S |      | Costs                    | 14,876.55 | 67.6
S |      | Profit before income tax |  7,138.45 | 32.4
  | 9990 | Income tax               |    659.45 | 3.0
S |      | Income tax               |    659.45 | 3.0
T |      | Profit                   |  6,479.00 | 29.4
"""
SHEET = """
H |      | Assets                          |
  | 1002 | Chequing                        | 18,745.24
  | 1003 | US account                      |  4,900.00
S |      | Cash and bank                   | 23,645.24
  | 1484 | Prepaid expenses                |    100.00
S |      | Other current assets            |    100.00
  | 1774 | Computers                       |  2,000.00
  | 1775 | Computers, depreciation to date |   -500.00
S |      | Long-term assets                |  1,500.00
T |      | Assets                          | 25,245.24
H |      | Liabilities                     |
  | 2680 | HST                             |  1,222.00
  | 2680 | Income tax owed                 |    659.45
  | 2680 | Payroll deductions owed         |    374.59
  | 2707 | Corporate card                  |     45.20
S |      | Current liabilities             |  2,301.24
S |      | Liabilities                     |  2,301.24
H |      | Equity                          |
  | 3500 | Common shares                   |    100.00
  | 3600 | Retained earnings               | 21,365.00
  | 3700 | Dividends                       | -5,000.00
  |      | Profit of the year              |  6,479.00
S |      | Equity                          | 22,944.00
T |      | Liabilities and equity          | 25,245.24
"""
CASH = """
S |      | Cash and bank at the beginning                  | 21,370.00
H |      | Operating activities                            |
  | 1060 | Customers owe us                                |  2,260.00
  | 2620 | We owe suppliers                                |   -565.00
  | 2624 | Wages owed                                      | -7,889.58
  | 2680 | HST                                             |    203.24
  | 2680 | Payroll deductions owed                         |   -749.18
  | 2707 | Corporate card                                  | -2,899.00
  | 2961 | Customer deposits and credits                   |    100.00
  | 8000 | Sales and services                              | 21,244.76
  | 8231 | Exchange differences                            |    -60.00
  | 8690 | Insurance                                       | -1,200.00
  | 8710 | Bank fees and interest                          |   -120.00
  | 8910 | Rent                                            | -1,000.00
  | 9110 | Subcontractors                                  | -1,500.00
  | 9150 | Computer costs                                  |   -685.00
S |      | Operating activities                            |  7,140.24
S |      | Investing activities                            |      0.00
H |      | Financing activities                            |
  | 2962 | Dividends declared, not yet paid                | -5,000.00
S |      | Financing activities                            | -5,000.00
  |      | Money in other currencies: change of the rate   |    135.00
S |      | Net change                                      |  2,275.24
T |      | Cash and bank at the end                        | 23,645.24
"""
TRIAL = """
  | 1002 | Chequing                        | 18,745.24 |
  | 1003 | US account                      |  4,900.00 |
  | 1484 | Prepaid expenses                |    100.00 |
  | 1774 | Computers                       |  2,000.00 |
  | 1775 | Computers, depreciation to date |           |    500.00
  | 2680 | HST                             |           |  1,222.00
  | 2680 | Income tax owed                 |           |    659.45
  | 2680 | Payroll deductions owed         |           |    374.59
  | 2707 | Corporate card                  |           |     45.20
  | 3500 | Common shares                   |           |    100.00
  | 3600 | Retained earnings               |           | 21,365.00
  | 3700 | Dividends                       |  5,000.00 |
  | 8000 | Sales and services              |           | 21,940.00
  | 8231 | Exchange differences            |           |     75.00
  | 8590 | Bad debts                       |    600.00 |
  | 8620 | Benefits                        |    589.35 |
  | 8670 | Depreciation                    |    500.00 |
  | 8690 | Insurance                       |  1,100.00 |
  | 8710 | Bank fees and interest          |    120.00 |
  | 8810 | Office                          |    113.00 |
  | 8910 | Rent                            |  1,000.00 |
  | 9060 | Wages                           |  8,424.00 |
  | 9110 | Subcontractors                  |  1,500.00 |
  | 9150 | Computer costs                  |    885.00 |
  | 9200 | Travel                          |     45.20 |
  | 9990 | Income tax                      |    659.45 |
T |      | Total                           | 46,281.24 | 46,281.24
"""
CUSTOMERS = """
  | Cedar Design Ltd    | 15,400.00 | 14,800.00 | 600.00
  | Lakeside Media Inc. |  4,080.00 |  4,080.00 |   0.00
  | Prairie Foods Ltd   |  2,400.00 |  2,400.00 |   0.00
  | Without a customer  |    135.00 |    135.00 |   0.00
T | Total               | 22,015.00 | 21,415.00 | 600.00
"""
SUPPLIERS = """
  | Delta Software     |   200.00 |          |   200.00 |   200.00 | 0.00
  | Harbour Insurance  |          | 1,200.00 | 1,200.00 | 1,200.00 | 0.00
  | Maple Works        | 1,500.00 |          | 1,500.00 | 1,500.00 | 0.00
  | Quay Rentals       | 1,000.00 |          | 1,000.00 | 1,000.00 | 0.00
  | Reno Hosting Inc.  |   685.00 |          |   685.00 |   685.00 | 0.00
  | Summit Computers   | 2,000.00 |          | 2,000.00 | 2,000.00 | 0.00
  | Without a supplier |          |   278.20 |   278.20 |   278.20 | 0.00
T | Total              | 5,385.00 | 1,478.20 | 6,863.20 | 6,863.20 | 0.00
"""
SALES_TAX = """
H | GST/HST                          | |
  | Sales with GST         |  2,400.00 |   120.00
  | Zero-rated sales       |  4,140.00 |
  | Sales with HST Ontario | 15,400.00 | 2,002.00
S | Sales                  | 21,940.00 | 2,122.00
  | Purchases              |  3,200.00 |  -416.00
  | Bad debts written off  |           |   -78.00
S | Net tax                |           | 1,628.00
  | Paid to or received from the CRA |  | -1,706.00
S | Owed at the beginning  |           | 1,300.00
T | Owed at the end        |           | 1,222.00
"""
PAYROLL = """
  | Regular pay | | 8,100.00
  | Vacation pay | | 324.00
S | Gross pay | 14 | 8,424.00
S | Income tax | 22 | 0.00
  | CPP contributions | 16 | 397.11
  | EI premiums | 18 | 137.31
S | Deductions | | 534.42
S | Net pay | | 7,889.58
  | CPP contributions of the employer | 27 | 397.11
  | EI premiums of the employer | 19 | 192.24
T | Total tax liability | 80 | 1,123.77
"""


@chapter
def test_the_reports_of_the_year(w, see):
    go(w, "2027-01-12")
    for report, want in (("PROFIT_LOSS", PROFIT), ("BALANCE_SHEET", SHEET), ("CASH_FLOW", CASH), ("TRIAL_BALANCE", TRIAL), ("INCOME_BY_CUSTOMER", CUSTOMERS), ("PURCHASES_BY_VENDOR", SUPPLIERS), ("SALES_TAX", SALES_TAX), ("PAYROLL", PAYROLL)):
        see.table(report, rows(table(w, report, fiscal_year=2026)), page(want))
    for report, moved in (("AR_AGING", set()), ("AP_AGING", set()), ("CUSTOMER_CREDITS", {"100.00", "-100.00"})):  # everybody has paid; what Prairie Foods paid too much was used
        see(report, {x for r in rows(table(w, report, fiscal_year=2026)) if r[0] == "T" for x in r[1:] if x}, {"Total", "0.00"} | moved)
    for report in ALL:
        r = ask(w, report, fiscal_year=2026)
        see(f"the checks of {report}", [x for x in holds(r["table"]) if not x[1]], [])


# ---------------------------------------------------------------- 8. the draft of the T2 return (section 9 of the plan)
@chapter
def test_the_draft_of_the_return(w, see):
    d = draft(w, CUT)
    for sheet, want in {
        "Return pages 1 to 3": {"300": "5638.45", "360": "5638.45"},
        "Return pages 4 to 9": {"400": "5638.45", "430": "1071.31", "550": "2142.61", "700": "507.45", "712": "0", "760": "152.00", "770": "659.45"},
        "Schedule 1": {"101": "659.45", "104": "500.00", "403": "2000.00", "300": "5638.45"},
        "Schedule 5": {"270": "648.42", "402": "496.42"},
        "Schedule 125": {"8000": "21940.00", "8089": "21940.00", "8231": "75.00", "8299": "22015.00", "8590": "600.00", "8620": "589.35", "8670": "500.00", "8690": "1100.00", "8710": "120.00", "8810": "113.00", "8910": "1000.00", "9060": "8424.00", "9110": "1500.00",
                         "9150": "885.00", "9200": "45.20", "9367": "14876.55", "9368": "14876.55", "9369": "7138.45", "9970": "7138.45", "9990": "659.45", "9999": "6479.00"},
        "Schedule 100": {"1002": "18745.24", "1003": "4900.00", "1484": "100.00", "1774": "2000.00", "1775": "-500.00", "2599": "25245.24", "2707": "45.20", "3499": "2301.24", "3500": "100.00", "3620": "22944.00", "3640": "25245.24", "3660": "21365.00", "3680": "6479.00", "3700": "5000.00",
                         "3849": "22844.00"},
        "T183": {"300": "5638.45", "700": "507.45", "712": "0", "760": "152.00"}}.items():
        got = d.get(sheet)
        see(sheet, {k: got.get(k) for k in want} if isinstance(got, dict) else got, {k: c(v) for k, v in want.items()})
    see("Schedule 8, the computer of class 50: allowance and what is left", [(r[0][:3], *r[9:11]) for r in d["Schedule 8"][:1]], [("50,", c("2000.00"), 0)])


# ---------------------------------------------------------------- 9. nothing is open except what the plan names (section 10 of the plan)
@chapter
def test_the_year_is_reviewed_and_only_what_the_plan_names_is_open(w, see):
    for side, want in (("EXPENSE", [("OFFICE_NOT_SET", None, None)]), ("INCOME", [])):  # the company rented a room: the program asks once whether it is a home
        r = web(w, "invoice_reconcile", fiscal_year=2026, side=side)["sides"][0]
        see(f"problems of the invoice check, {side}", [(p["code"], p.get("party"), p.get("number")) for p in r["problems"]], want)
    r = web(w, "invoice_answer", fiscal_year=2026, side="EXPENSE", answers=[{"subject": "COST:OFFICE", "question": "FINDING", "target": "OFFICE_NOT_SET", "answer": "ACCEPT", "reason": "It is no home: all of it is a cost of the company"}])
    see("the question about the room is answered", r["counts"]["by_code"], {})
    r = web(w, "reconcile_year", fiscal_year=2026)
    # 36 bank lines, four payments of HST, wages and the employer's share of three pay runs: every one has its entry, and every entry of a bank account its line
    see("differences of the reconciliation", (r["open_differences"], {k: x["groups"] for k, x in r["counts"].items() if x["n"]}), (0, {"CRA": {"AGREES": 2}, "GST": {"AGREES": 4}, "BANK": {"AGREES": 36}, "COSTS": {"AGREES": 1}, "BALANCE": {"AGREES": 3}, "PAYROLL": {"AGREES": 6}, "INVOICES": {"AGREES": 12, "EXPLAINED": 3}}))
    see("the accounts against their statements", {a["name"]: a["state"] for a in check(w)["accounts"]}, {"Chequing": "OK", "Corporate card": "OK", "US account": "OK"})
    open_points = web(w, "year_review", fiscal_year=2026)["missing"]
    see("what stands before the review", sorted({(x["code"], x.get("paper")) for x in open_points}, key=str), [("ACCOUNT_WITHOUT_PAPER", "PAPER_ASSETS"), ("ACCOUNT_WITHOUT_PAPER", "PAPER_PAYROLL"), ("ACCOUNT_WITHOUT_PAPER", "PAPER_PREPAID")])
    see("all points before the review", [x for x in open_points if x["code"] != "ACCOUNT_WITHOUT_PAPER"], [])
    wanted = sorted({x["paper"] for x in open_points if x.get("paper")})
    if wanted:
        see("the papers are chosen", web(w, "paper_choose", fiscal_year=2026, kind="PAPER", codes=wanted, state="NEEDED", reason="Accounts of the balance sheet")["changed"], len(wanted))
    r = web(w, "year_review", fiscal_year=2026)
    see("nothing is missing", r["missing"], [])
    see.done()
    see("the review", web(w, "year_review_set", fiscal_year=2026, act="REVIEWED")["stage"], "REVIEWED")
    web(w, "calendar_update")
    home = web(w, "worklist")["overview"]
    see("the next days", [(x["rule"], x["due"], x.get("amount")) for x in home["deadlines"]], [("REMITTANCE", "2027-01-15", 37459), ("GST-RETURN", "2027-01-31", None)])
    see("the deadlines of the year", {d["rule"]: d["due"] for d in web(w, "calendar_list")["deadlines"] if d["state"] == "OPEN" and d["to"] == CUT}, {"GST-RETURN": "2027-01-31", "T4": "2027-02-28", "T5": "2027-02-28", "T2-BALANCE": "2027-03-31", "T2-RETURN": "2027-06-30"})
    see("nothing else waits", {k: home[k] for k in ("bills_wait", "bank_files", "lines_clarify", "sale_drafts", "sale_reminders") if home.get(k)}, {})


# ---------------------------------------------------------------- the same books on paper: the 15 reports, the internal reports and the resolution are drawn to be looked at
# 5.36
def test_the_reports_and_the_resolution_of_the_year_are_drawn(byr, tmp_path, capsys):
    if byr.get("stopped"):
        pytest.fail(f"not reached: {byr['stopped']} did not come to its end", pytrace=False)
    w = byr
    asked = [(r, {}) for r in (*ALL, "PAYROLL", "PAYROLL_BENEFITS")] + [("PROFIT_LOSS", {"span": "Q2", "compare": "BEFORE"}), ("AR_AGING", {"span": "DAYS", "to": "2026-05-31"}), ("AP_AGING", {"span": "DAYS", "to": "2026-05-31"})]
    made_of = [web(w, "book_report_make", report=r, fiscal_year=2026, **p)["output_id"] for r, p in asked] + [web(w, "internal_report_make", fiscal_year=2026, span="YEAR")["output_id"]]
    drawn = w["inst"].sql("SELECT o.report, o.name, o.spec, NULL FROM tfai_output o WHERE o.company_id = %s AND (o.id = ANY (%s::uuid[]) OR o.report = 'DIVIDEND_RESOLUTION') ORDER BY o.requested_at, o.name", [w["bk"].cid, made_of])
    assert len(drawn) == 20 and {r[0] for r in drawn} >= {"DIVIDEND_RESOLUTION"}, [r[:2] for r in drawn]
    pictures.papers(capsys, tmp_path, "report", "tests/test_step7_pictures.py", drawn)
