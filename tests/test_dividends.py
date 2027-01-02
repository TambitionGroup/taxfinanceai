# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the dividend plan (banking 0068: dividend_run.sql, dividend_act.sql; R-130, R-183 and R-273; criteria 17.5, 17.6, 17.8 and 17.30 to
17.33; field rules F-507, F-514 and F-522 to F-527): the three limits of one invented company, each with its parts and the line of the balance sheet behind it; one
company for each limit that stops a dividend alone; the division by shares; the way from the plan to the payment, in which no state is skipped; the limits
counted again on the day of payment; what a wrong field says; who may do what. The page has its tests in worker/test/dividend.test.mjs.
Every name, number and amount is made up; every expected value is worked out here by hand."""
import uuid
from datetime import datetime, timezone

import pytest

from .platform_world import platform
from .test_bill_papers import acc, firm, owed, register
from .test_book_accounts import did as laid
from .test_book_accounts import journal, lay
from .test_book_reports import ask, pays
from .test_ledger_book import bank, lock
from .test_rights import GMAIL, NAME, ai, by, me, sign_in
from .test_sale_papers import count, customer, invoice, leave, row
from .test_settle_papers import balance, confirm, did, last, line, offers
from .test_trade_records import add, call, faults
from .test_transactions import (
    STAFF_OWNER,
    act,
    enter,
    no,
    out,
    part,
    rec,
    review,
    reviewed,
)
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp15_registers import made, paper, put
from .test_wp16_cpa import sheets

OWED = "Dividends declared, not yet paid"
GET, DO = "dividend_get", "dividend_do"


@pytest.fixture(scope="module")
def dvd(tmp_path_factory, bootstrapped):
    """The installation of these tests; every test sets the clock itself and has a company of its own."""
    w = made(tmp_path_factory, "dvd", ledger=False, accept=False)
    w["inst"].as_delivered()
    return w


def on(w, month, day):
    at(w["inst"], datetime(2026, month, day, 15, tzinfo=timezone.utc))


def new(dvd, name, *people):
    """A company on 1 October 2026 whose shareholders stand in the register, each with an account of its own: (name, what the register says of the shares)."""
    on(dvd, 10, 1)
    w = firm(dvd, name)
    for n, (who, shares) in enumerate(people):
        own = STAFF_OWNER if n == 0 else laid(lay(w, f"Company owes {who}", above=STAFF_OWNER))["name"]
        put(w, "SHAREHOLDER", name=who, relation="SHAREHOLDER", account=own, **({"shares": shares} if shares else {}))
    return w


PAIR = (("Robin Birch", "60 Common"), ("Sam Cedar", "40 Common"))


def into(w, day, amount, account, what="Money that came in", **more):
    return enter(w, "IN", {**out(w, day, amount, part(w, account, **more)), "what": what})


def spend(w, day, amount):
    """Computers, bought without tax: the money becomes another asset, the profit stays as it is."""
    return enter(w, "OUT", out(w, day, amount, part(w, "Computers", **{"class": "50"}, in_service=day, name="Servers of the shop"), what="Servers of the shop"))


def rich(w):
    """What the three limits are made of. On 1 October: bank 60,000.00 and computers 74,900.00; debts 13,000.00 HST, 9,000.00 to a supplier, 12,000.00 income tax and 20,000.00 to a bank; 1,000.00 share
    capital, 1,900.00 contributed surplus; income 100,000.00 less rent 1,000.00, office 9,000.00 and income tax 12,000.00, a profit of 78,000.00."""
    into(w, "2026-01-05", "1000.00", "Common shares")
    into(w, "2026-01-05", "1900.00", "Contributed surplus")
    into(w, "2026-01-10", "20000.00", "Long-term loans")
    c = customer(w, "Maple Synthetic")
    pays(w, c, leave(w, invoice(w, c, row("Design", "100000.00"), date="2026-08-03")), "2026-08-20", "113000.00")
    enter(w, "OUT", out(w, "2026-08-31", "1000.00", part(w, "Rent"), what="Rent of August"))
    owed(w, add(w, "SUPPLIER", "Oak Office Supplies"), "9000.00", "2026-09-10", due="2026-11-10")
    journal(w, "2026-09-30", "12000.00", acc(w, "Income tax"), acc(w, "Income tax owed"), what="Income tax of the year")
    spend(w, "2026-09-15", "74900.00")
    put(w, "LOAN", source=paper(w, "loan.pdf"), type="LOAN", party="Harbour Bank", currency="CAD", principal="20000.00", start="2026-09-15", payment="1000.00", every="MONTH", first_payment="2026-10-15")
    return w


def small(w):
    """100.00 share capital and 5,000.00 income. The tax of 5,000.00 is 584.79: 0.09 + (0.032 x 181 + 0.022 x 184) / 365 = 0.1169589 of it. Possible: 5,000.00 - 584.79 = 4,415.21."""
    into(w, "2026-01-05", "100.00", "Common shares")
    into(w, "2026-02-05", "5000.00", "Other income", tax="0")
    return w


def get(w, **p):
    return web(w, GET, **p)


def one(w, d):
    return get(w, id=d["id"])["record"]


def step(w, action, d=None, **p):
    """One press of the page; the raw answer. d: the plan as the page shows it, without it a new one."""
    return call(w, DO, action=action, **{**({"id": d["id"], "version_no": d["version_no"]} if d else {"new_id": str(uuid.uuid4())}), **p})


def plan(amount="20000.00", **more):
    return {"amount": amount, "pay_day": "2026-10-15", "sure": "YES", **more}


def accepted(w, *p, d=None, **more):
    return did(step(w, "ACCEPT", d, values=plan(*p, **more)))


def declared(w, d, day="2026-10-01", **more):
    return did(step(w, "DECLARE", d, values={"declared": day, "source": str(paper(w, "resolution.pdf")), **more}))


def limits(g):
    return {t["key"]: t["minor"] for t in g["tests"]}


def parts(g, key):
    return [(p["says"], p["minor"]) for t in g["tests"] if t["key"] == key for p in t["parts"]]


def papers(w):
    """How many drafts of a resolution were ordered, and the version of the newest one."""
    return w["inst"].sql("SELECT count(*), max(version_no) FROM tfai_output WHERE company_id = %s AND report = 'DIVIDEND_RESOLUTION'", [w["bk"].cid])[0]


def home(w):
    return [(x["what"], x.get("name"), x["minor"]) for x in w["inst"].sql("SELECT tfai_home_waits(%s)", [w["bk"].cid])[0][0]["dividends"]]


def spec(w, d):
    return w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND id = %s", [w["bk"].cid, one(w, d)["paper"]["output_id"]])[0][0]


def said(w, d):
    """The text of the draft of the resolution, line by line."""
    return [r[0] for r in spec(w, d)["sheets"][0]["rows"]]


def days(w):
    """The day on which each holder was paid, as the register has it."""
    return {x["recipient"]: x.get("paid") for x in register(w, "DIVIDEND")}


def untouched(w):
    """What a plan must never change: the number of entries and of dividends in the register."""
    return count(w, "tfai_entry"), register(w, "DIVIDEND")


# ---------------------------------------------------------------- 1. the three limits (R-273)
# 17.30
def test_the_lowest_of_three_limits_is_what_is_possible_and_every_part_opens(dvd):
    w = rich(new(dvd, "DVA", PAIR[0]))
    g = get(w)["limits"]
    assert (g["day"], g["months"], g["to"], limits(g), g["possible"], g["failed"]) == ("2026-10-01", 3, "2027-01-01", {"EARNED": 7800000, "SOLVENT": 7990000, "CASH": 2300000}, 2300000, [])
    assert parts(g, "EARNED") == [("Retained earnings", 0), ("Profit of the year to date", 7800000), ("Dividends declared", 0), ("Income tax that is not in the books", 0)]
    assert parts(g, "SOLVENT") == [("Assets", 13490000), ("Debts", -5400000), ("Income tax that is not in the books", 0), ("Share capital", -100000)]
    assert parts(g, "CASH") == [("Bank and cash", 6000000), ("Open bills", -900000), ("GST/HST", -1300000), ("Income tax", -1200000), ("Loan payments", -300000)]
    # the HST of the third quarter is due on 31 October, a Saturday; the income tax three months after the year; the bill on its own day
    assert [(x["day"], x["kind"], x["side"], x["minor"], x["late"], x["est"]) for x in g["items"]] == [
        ("2026-10-15", "LOAN", "OUT", 100000, False, False), ("2026-11-02", "HST", "OUT", 1300000, False, False), ("2026-11-10", "BILL", "OUT", 900000, False, False),
        ("2026-11-15", "LOAN", "OUT", 100000, False, False), ("2026-12-15", "LOAN", "OUT", 100000, False, False), ("2027-03-31", "TAX", "OUT", 1200000, False, True)]
    assert (g["tax"][0]["profit"], g["tax"][0]["basis"], g["tax"][0]["tax"], g["tax"][0]["booked"], g["tax"][0]["ahead"]) == (9000000, "SMALL", 1052630, 1200000, 0)
    assert "No statement is confirmed yet: Chequing, Corporate card" in g["notes"]
    assert "Debts without a known day of payment, not taken off the free cash: Long-term loans 20,000.00" in g["notes"]
    # a part with a line opens the same amount in the balance sheet of that day; a part of nil has nothing to open
    for p in (p for t in g["tests"] for p in t["parts"] if "line" in p):
        assert p["minor"] != 0 and p["line"], p
        assert abs(ask(w, "BALANCE_SHEET", span="DAYS", to="2026-10-01", line=p["line"], col="v")["figure"]["sum"]) == abs(p["minor"]), p
    assert not [p for t in g["tests"] for p in t["parts"] if p["minor"] == 0 and "line" in p]
    # the plan that the page offers: the most that is possible, in two weeks
    a = get(w)
    assert a["form"] == {"amount": "23000.00", "pay_day": "2026-10-15", "months": 3, "class": "Common shares", "designation": "NOT_ELIGIBLE"}
    assert [(p["name"], p["number"]) for p in a["people"]] == [("Robin Birch", "60")] and (a["holder"], a["grip"], a["faults"], a["plans"], a["others"]) == (True, None, [], [], [])
    assert faults(step(w, "PROPOSE", values=plan("23000.01"))) == {"amount": "At most 23,000.00 is possible today."}
    # one month ahead: only the HST, the income tax and one payment of the loan are taken off; the bill is due later
    assert limits(get(w, months=1)["limits"]) == {"EARNED": 7800000, "SOLVENT": 7990000, "CASH": 3400000}
    # a lower value of the assets counts only for the second limit
    g = get(w, value="70000.00")["limits"]
    assert (limits(g), g["possible"], parts(g, "SOLVENT")[0]) == ({"EARNED": 7800000, "SOLVENT": 1500000, "CASH": 2300000}, 1500000, ("Assets at the lower value", 7000000))
    assert "line" not in next(p for t in g["tests"] for p in t["parts"] if p["says"] == "Assets at the lower value")
    for p, field, says in (({"months": 0}, "months", "Enter 1 to 12 months."), ({"months": 13}, "months", "Enter 1 to 12 months."), ({"value": "1.234"}, "value", "Enter an amount with at most 2 decimals."),
                           ({"value": "much"}, "value", "Enter an amount from 0.00 to 999,999,999.99."), ({"value": "134900.01"}, "value", "The value is above the assets in the books, 134,900.00. Enter a lower value or nothing.")):
        b = get(w, **p)
        assert [(f["field"], f["rule"], f["says"]) for f in b["faults"]] == [(field, "F-514", says)] and b["limits"]["possible"] == 2300000, p
    # two accounts make the share capital: the part opens the whole balance sheet
    laid(lay(w, "Preferred shares", above="Common shares"))
    into(w, "2026-09-20", "500.00", "Preferred shares")
    capital = next(p for t in get(w)["limits"]["tests"] for p in t["parts"] if p["says"] == "Share capital")
    assert capital == {"says": "Share capital", "minor": -150000, "line": ""}


# 17.5, 17.31
def test_each_limit_stops_a_dividend_alone_and_is_named(dvd):
    def check(w, want, failed, **values):
        g = get(w, **({"value": values["value"]} if values else {}))
        assert (limits(g["limits"]), g["limits"]["possible"], g["limits"]["failed"], "amount" in g["form"]) == (want, 0, [failed], False)
        before = untouched(w)
        for v in ({}, {"amount": "1.00"}):
            assert faults(step(w, "PROPOSE", values={**v, **values})) == {"amount": "No dividend is possible today."}
        assert faults(step(w, "ACCEPT", values=plan("1.00", **values))) == {"amount": "No dividend is possible today."}
        assert untouched(w) == before and get(w)["plans"] == []

    # nothing was earned: contributed surplus is no profit
    w = new(dvd, "DVB", PAIR[0])
    into(w, "2026-01-05", "1000.00", "Common shares")
    into(w, "2026-01-05", "10000.00", "Contributed surplus")
    enter(w, "OUT", out(w, "2026-02-05", "500.00", part(w, "Rent"), what="Rent of February"))
    check(w, {"EARNED": -50000, "SOLVENT": 950000, "CASH": 1050000}, "EARNED")
    # the assets could be sold for 900.00 only: less 584.79 tax and 1,000.00 share capital
    w = new(dvd, "DVC", PAIR[0])
    into(w, "2026-01-05", "1000.00", "Common shares")
    into(w, "2026-02-05", "5000.00", "Other income", tax="0")
    check(w, {"EARNED": 441521, "SOLVENT": -68479, "CASH": 541521}, "SOLVENT", value="900.00")
    # the money is spent: 500.00 in the bank, 2,000.00 tax owed
    w = new(dvd, "DVD", PAIR[0])
    into(w, "2026-01-05", "1000.00", "Common shares")
    into(w, "2026-02-05", "10000.00", "Other income", tax="0")
    journal(w, "2026-09-30", "2000.00", acc(w, "Income tax"), acc(w, "Income tax owed"), what="Income tax of the year")
    spend(w, "2026-09-15", "10500.00")
    check(w, {"EARNED": 800000, "SOLVENT": 800000, "CASH": -150000}, "CASH")
    # income tax of the year before stands beside it: it was due on 31 March 2026, that of this year is due with its own return
    journal(w, "2026-01-02", "300.00", acc(w, "Retained earnings"), acc(w, "Income tax owed"), what="Income tax of 2025")
    assert [(x["day"], x["ref"], x["minor"], x["late"], x["est"]) for x in get(w)["limits"]["items"]] == [("2026-10-01", "2025-12-31", 30000, True, False), ("2027-03-31", "2026-12-31", 200000, False, True)]


# ---------------------------------------------------------------- 2. the division by shares (R-273)
# 17.33
def test_the_amount_follows_the_shares_and_an_eligible_dividend_the_pool(dvd):
    w = rich(new(dvd, "DVE", *PAIR))
    d = did(step(w, "PROPOSE", values={"amount": "10000.00"}))
    assert [(x["name"], x["number"], x["minor"]) for x in d["shares"]] == [("Robin Birch", "60", 600000), ("Sam Cedar", "40", 400000)] and (d["stage"], d["minor"], d["pay_day"]) == ("OFFERED", 1000000, "2026-10-15")
    assert faults(step(w, "ACCEPT", d, values=plan("10000.00", designation="ELIGIBLE"))) == {
        "designation": "The CPA has entered no balance of the general rate income pool (GRIP). Choose: not eligible."}
    put(w, "TAX_BALANCE", type="GRIP", day="2025-12-31", amount="8000.00", status="CONFIRMED_BY_CPA")
    assert get(w)["grip"] == 800000
    assert faults(step(w, "ACCEPT", d, values=plan("10000.00", designation="ELIGIBLE"))) == {
        "designation": "At most 8,000.00 can be an eligible dividend, the balance of the general rate income pool (GRIP)."}
    d = accepted(w, "8000.00", d=d, designation="ELIGIBLE")
    assert [x["minor"] for x in d["shares"]] == [480000, 320000] and any("is designated as an eligible dividend" in x and "written notice" in x for x in said(w, d))
    declared(w, d)
    assert get(w)["grip"] == 0 and {x["designation"] for x in register(w, "DIVIDEND")} == {"ELIGIBLE"}
    assert faults(step(w, "PROPOSE", values={"amount": "1.00", "designation": "ELIGIBLE"})) == {"designation": "At most 0.00 can be an eligible dividend, the balance of the general rate income pool (GRIP)."}


# 17.33, the rest of a cent; F-525
def test_the_parts_add_up_to_the_cent_and_a_person_without_shares_gets_nothing(dvd):
    w = small(new(dvd, "DVF", ("Robin Birch", "1"), ("Sam Cedar", "1"), ("Kim Dogwood", "1")))
    people = [p["item"] for p in get(w)["people"]]
    assert [(p["name"], p["number"]) for p in get(w)["people"]] == [("Robin Birch", "1"), ("Sam Cedar", "1"), ("Kim Dogwood", "1")]

    def shares(*numbers):
        return [{"item": i, "number": x} for i, x in zip(people, numbers, strict=True)]

    d = did(step(w, "PROPOSE", values={"amount": "100.00"}))
    assert [x["minor"] for x in d["shares"]] == [3333, 3334, 3333]  # 33.333, 66.667 and 100.00, each rounded, less the part before
    assert faults(step(w, "PROPOSE", d, values={"amount": "0.01"})) == {"amount": "The amount is too small to be divided by these shares."}
    d = did(step(w, "PROPOSE", d, values={"shares": shares("2.5", "0", "1,000")}))
    assert [(x["name"], x["number"], x["minor"]) for x in d["shares"]] == [("Robin Birch", "2.5", 25), ("Kim Dogwood", "1000", 9975)]  # 100.00 x 2.5 / 1,002.5 = 0.249
    # who gets nothing stays so when something else is changed
    d = did(step(w, "PROPOSE", d, values={"amount": "1002.50"}))
    assert [(x["name"], x["minor"]) for x in d["shares"]] == [("Robin Birch", 250), ("Kim Dogwood", 100000)]
    assert [p["number"] for p in get(w, id=d["id"])["people"]] == ["2.5", "0", "1000"]
    for numbers, want in ((("", "1", "1"), {"shares_1_number": "Enter the number of shares, or 0."}), (("1", "1.23456", "-1"), {"shares_2_number": "Enter a number with at most 4 decimals.", "shares_3_number": "Enter a number with at most 4 decimals."}),
                          (("0", "0", "0"), {"shares_1_number": "Enter the number of shares of at least one person."})):
        assert faults(step(w, "PROPOSE", d, values={"shares": shares(*numbers)})) == want, numbers
    for bad, want in (({"shares": [{"item": str(uuid.uuid4()), "number": "1"}]}, ("E-INPUT", "shares")), ({"shares": "all"}, ("E-INPUT", "shares")), ({"colour": "blue"}, ("E-INPUT", "colour"))):
        assert no(step(w, "PROPOSE", d, values=bad)) == want, bad
    # the percentages count when nobody has a number of shares; one person alone needs neither
    w = new(dvd, "DVG")
    small(w)
    assert faults(step(w, "PROPOSE", values={"amount": "100.00"})) == {"shares": "No shareholder stands in the registers. Enter the shareholders there first."}
    put(w, "SHAREHOLDER", name="Robin Birch", relation="SHAREHOLDER", account=STAFF_OWNER)
    d = did(step(w, "PROPOSE", values={"amount": "100.00"}))
    assert [(x["name"], x.get("number"), x["minor"]) for x in d["shares"]] == [("Robin Birch", None, 10000)]
    put(w, "SHAREHOLDER", item=get(w)["people"][0]["item"], reason="The percentages were agreed", percent="75")
    put(w, "SHAREHOLDER", name="Sam Cedar", relation="SPOUSE", account=laid(lay(w, "Company owes Sam Cedar", above=STAFF_OWNER))["name"], percent="25")
    put(w, "SHAREHOLDER", name="Kim Dogwood", relation="RELATED_PERSON", account=laid(lay(w, "Company owes Kim Dogwood", above=STAFF_OWNER))["name"])  # related, but without shares
    assert [(p["name"], p["number"]) for p in get(w)["people"]] == [("Robin Birch", "75"), ("Sam Cedar", "25")]


# ---------------------------------------------------------------- 3. from the plan to the payment (R-130, R-183, R-273)
# 17.6
def test_a_plan_changes_neither_register_nor_books_and_its_draft_says_what_was_accepted(dvd):
    w = rich(new(dvd, "DVH", *PAIR))
    before, c, key = untouched(w), {"company_id": w["bk"].cid}, str(uuid.uuid4())
    # an AI works out a plan: nobody accepted it, so there is not even a draft
    r = w["inst"].call(w["bk"].owner, DO, **c, action="PROPOSE", new_id=key, values={})
    d = r["record"]
    assert (r["outcome"], d["stage"], d["minor"], d["version_no"], "paper" in d, untouched(w), papers(w)) == ("RECORDED", "OFFERED", 2300000, 1, False, before, (0, None))
    assert home(w) == [("OFFERED", None, 2300000)] and w["inst"].call(w["bk"].owner, DO, **c, action="PROPOSE", new_id=key, values={})["outcome"] == "UNCHANGED"
    for action in ("ACCEPT", "DECLARE", "CHECK", "WITHDRAW", "PAPER"):
        assert w["inst"].call(w["bk"].owner, DO, **c, action=action, id=d["id"], version_no=1, values=plan())["code"] == "E-USER-ACTION-REQUIRED", action
    assert no(step(w, "DECLARE", d, values={"declared": "2026-10-01"}))[0] == "E-DIVIDEND-STATE"  # no state can be skipped
    # the owner changes the amount and accepts
    d = accepted(w, "20000.00", d=d)
    assert (d["stage"], d["minor"], d["version_no"], [x["minor"] for x in d["shares"]], d["paper"]["state"], d["paper"]["version"]) == ("PROPOSED", 2000000, 2, [1200000, 800000], "REQUESTED", 1)
    assert untouched(w) == before and home(w) == [] and [h["state"] for h in d["history"]] == ["PROPOSED", "OFFERED"]
    text = said(w, d)
    assert text[0] == "Resolution of the directors of CO-DVH Synthetic" and text[2].startswith("1. A dividend of $20,000.00 in total is declared on the shares of the class: Common shares. It is payable on October 15, 2026 to ")
    assert text[3] == "2. The dividend is not designated as an eligible dividend for the purposes of the Income Tax Act (Canada)."
    assert text[5:] == ["Figures behind point 3, as of October 1, 2026", "Earnings that can be given out, after estimated income tax: $78,000.00", "Assets less debts and share capital: $79,900.00",
                        "Cash that is free, after the payments of the next 3 months: $23,000.00"]
    x = spec(w, d)
    assert x["sheets"][1]["rows"] == [["Robin Birch", "60", 1200000], ["Sam Cedar", "40", 800000]] and x["draft"] == "Draft. It has no effect before it is signed."
    # the same press again, and another one with other values: one draft, which says the last of them
    assert step(w, "ACCEPT", d, values=plan("20000.00"))["outcome"] == "UNCHANGED" and did(step(w, "PAPER", d))["version_no"] == 2
    old, d = d, accepted(w, "15000.00", d=d, value="120000.00", months="1")
    assert "$15,000.00" in said(w, d)[2] and said(w, d)[-2:] == ["Cash that is free, after the payments of the next 1 month: $34,000.00", "The value of the assets was entered by a person: $120,000.00"]
    assert papers(w) == (1, 1)
    assert no(step(w, "ACCEPT", old, values=plan("15000.00"))) == ("E-STATE-TRANSITION", None) and step(w, "ACCEPT", old, values=plan())["version_no"] == 3
    # the plan is given up: a reason, no trace in the books, no way back
    assert faults(step(w, "WITHDRAW", d)) == {"reason": "Enter the reason, at least 3 characters."}
    gone = did(step(w, "WITHDRAW", d, reason="The money is needed for a machine"))
    assert (gone["stage"], gone["reason"], untouched(w)) == ("WITHDRAWN", "The money is needed for a machine", before)
    assert step(w, "WITHDRAW", gone, reason="Again")["outcome"] == "UNCHANGED"
    for action in ("PROPOSE", "ACCEPT", "DECLARE", "CHECK", "PAPER"):
        r = step(w, action, gone, values=plan(), n=1)
        assert (r["code"], r["number"], r["state"]) == ("E-DIVIDEND-STATE", "1", "WITHDRAWN"), action
    # an offered plan goes without a reason
    assert did(step(w, "WITHDRAW", did(step(w, "PROPOSE", values={}))))["reason"] == "The plan was not taken."


# 17.8
def test_a_dividend_goes_from_proposed_to_verified_and_no_state_is_skipped(dvd):
    w = rich(new(dvd, "DVI", *PAIR))
    before = untouched(w)
    d = accepted(w)
    assert (d["stage"], untouched(w)) == ("PROPOSED", before)
    # declared: the signed resolution with its day. Only now the register and the books change
    on(w, 10, 2)
    d = declared(w, d, "2026-10-02")
    assert (d["stage"], d["declared_on"], d["pay_day"], d["open"], d["source"]["name"]) == ("DECLARED", "2026-10-02", "2026-10-15", 2000000, "resolution.pdf")
    assert last(w, d["entry_no"]) == (1, "POSTED", [("Dividends", 2000000, 0, None), (OWED, 0, 1200000, None), (OWED, 0, 800000, None)])
    e = rec(w, d["entry_no"])
    assert (e["day"], e["says"], [x.get("party") for x in e["lines"]]) == ("2026-10-02", "Dividend 1 declared: Common shares", [None, "Robin Birch", "Sam Cedar"])
    assert (e["owner"]["kind"], e["owner"]["number"], e["paper_source"]) == ("DIVIDEND", d["id"], {"source_id": d["source"]["source_id"]})  # the entry leads to the plan and to the signed resolution
    assert sorted((x["recipient"], x["amount"], x["declared"], x["shares"], x["designation"], x.get("paid"), x["note"]) for x in register(w, "DIVIDEND")) == [
        ("Robin Birch", 1200000, "2026-10-02", "Common shares", "NOT_ELIGIBLE", None, "Dividend 1, part 1 of 2"), ("Sam Cedar", 800000, "2026-10-02", "Common shares", "NOT_ELIGIBLE", None, "Dividend 1, part 2 of 2")]
    assert count(w, "tfai_entry") == before[0] + 1 and home(w) == [] and "T5 slips" not in {k for k, v in sheets(w, "T5_DRAFTS").items() if v}
    assert step(w, "DECLARE", d, values={"declared": "2026-10-02", "source": d["source"]["source_id"]})["outcome"] == "UNCHANGED"
    assert step(w, "CHECK", d, n=1)["code"] == "E-DIVIDEND-STATE"  # there is no bank line to check
    # payable: the day has come. The system names the amounts and the persons and does nothing itself
    on(w, 10, 15)
    assert one(w, d)["stage"] == "PAYABLE" and home(w) == [("PAYABLE", "Robin Birch", 1200000), ("PAYABLE", "Sam Cedar", 800000)] and count(w, "tfai_entry") == before[0] + 1
    # paid: each share is linked to its bank line
    on(w, 10, 21)
    st = bank(w, "2026-10-01", "2026-10-20", [("2026-10-15", "TRANSFER ROBIN BIRCH", "-12000.00"), ("2026-10-16", "CHEQUE 0042", "-8000.00")], "60000.00")
    o = offers(w, st)
    assert {k: (x["kind"], x["code"], x["number"]) for k, x in o.items()} == {"TRANSFER ROBIN BIRCH": ("DIVIDEND", "D101", "Robin Birch"), "CHEQUE 0042": ("DIVIDEND", "D102", "Sam Cedar")}
    confirm(w, st, *o)
    d = one(w, d)
    paid = {"Robin Birch": "2026-10-15", "Sam Cedar": "2026-10-16"}
    assert (d["stage"], d["open"], balance(w, OWED), days(w)) == ("PAID", 0, 0, paid)
    assert [(x["paid_on"], x["bank_says"], x["names"], x["in_time"], x["agrees"]) for x in d["shares"]] == [("2026-10-15", "TRANSFER ROBIN BIRCH", True, True, True), ("2026-10-16", "CHEQUE 0042", False, True, False)]
    assert last(w, rec(w, line(w, "CHEQUE 0042"))["no"])[2] == [("Chequing", 0, 800000, None), (OWED, 800000, 0, None)]
    # the T5 drafts of the calendar year of the payment: 115 percent, and 9.0301 percent of that
    slips = {x[0]: (x[1], x[4:7]) for x in sheets(w, "T5_DRAFTS")["T5 slips"]}
    assert slips == {"Robin Birch": ("1 Individual", [1200000, 1380000, 124615]), "Sam Cedar": ("1 Individual", [800000, 920000, 83077])}
    # verified: the cheque does not name the person, so a person says that it was this share
    assert home(w) == [("CHECK", "Sam Cedar", 800000)]
    assert step(w, "CHECK", d, n=1)["outcome"] == "UNCHANGED" and no(step(w, "CHECK", d, n=9)) == ("E-NOT-FOUND", "n")
    d = did(step(w, "CHECK", d, n=2, reason="The cheque is in the archive"))
    assert (d["stage"], home(w), d["shares"][1]["agrees"], "at" in d["shares"][1]["checked"]) == ("VERIFIED", [], True, True)
    # the payment of a declared dividend keeps it
    r = step(w, "WITHDRAW", d, reason="It was a mistake")
    assert (r["code"], r["number"], r["name"]) == ("E-DIVIDEND-PAID", "1", "Robin Birch")
    # the line was something else: the debt, the register and the state go back, and it can be taken again
    did(act(w, rec(w, line(w, "TRANSFER ROBIN BIRCH"))["booking"], "BACK"))
    assert (one(w, d)["stage"], balance(w, OWED), days(w)) == ("PAYABLE", -1200000, {**paid, "Robin Birch": None})
    did(call(w, "entry_do", action="OWED", line=line(w, "TRANSFER ROBIN BIRCH"), owed="D101"))
    assert (one(w, d)["stage"], balance(w, OWED), days(w)) == ("VERIFIED", 0, paid)


# 17.8, what must not happen
def test_a_bank_line_called_dividend_without_a_resolution_stays_an_open_question(dvd):
    w = small(new(dvd, "DVJ", PAIR[0]))
    accepted(w, "3000.00")  # a plan alone is no debt either
    on(w, 10, 21)
    st = bank(w, "2026-10-01", "2026-10-20", [("2026-10-15", "DIVIDEND ROBIN BIRCH", "-3000.00")], "5100.00")
    assert offers(w, st) == {}
    confirm(w, st)
    b = rec(w, line(w, "DIVIDEND ROBIN BIRCH"))
    assert (b["kind"], b["offers"], register(w, "DIVIDEND"), balance(w, OWED, "Dividends")) == ("CLARIFY", [], [], 0)
    assert no(call(w, "entry_do", action="OWED", line=line(w, "DIVIDEND ROBIN BIRCH"), owed="D101")) == ("E-SETTLE-LINE", "GONE")
    a = get(w)
    assert ([p["stage"] for p in a["plans"]], a["others"]) == (["PROPOSED"], []) and "Transactions that still have to be clarified: 1" in a["limits"]["notes"]
    # a dividend that a person enters in the register is shown, but it is no plan
    put(w, "DIVIDEND", source=paper(w, "older.pdf"), declared="2026-03-01", recipient="Robin Birch", amount="250.00", shares="Common shares", paid="2026-03-05", designation="NOT_ELIGIBLE")
    assert get(w)["others"] == [{"name": "Robin Birch", "minor": 25000, "declared_on": "2026-03-01", "paid_on": "2026-03-05"}]


# 17.32
def test_the_limits_are_counted_again_on_the_day_of_payment(dvd):
    w = rich(new(dvd, "DVK", *PAIR))
    d = declared(w, accepted(w))
    now = one(w, d)["now"]
    assert (limits(now), now["enough"]) == ({"EARNED": 7800000, "SOLVENT": 7990000, "CASH": 2300000}, True)
    on(w, 10, 15)
    spend(w, "2026-10-15", "18000.00")
    entries = count(w, "tfai_entry")
    g = one(w, d)
    # 42,000.00 in the bank, less the bill, the HST, the income tax and three payments of the loan (15 November to 15 January); the dividend itself is counted again
    assert (g["stage"], limits(g["now"]), g["now"]["possible"], g["now"]["enough"]) == ("PAYABLE", {"EARNED": 7800000, "SOLVENT": 7990000, "CASH": 500000}, 500000, False)
    assert parts(g["now"], "CASH") == [("Bank and cash", 4200000), ("Open bills", -900000), ("GST/HST", -1300000), ("Income tax", -1200000), ("Loan payments", -300000), ("Dividends declared and not paid", -2000000),
                                       ("This dividend, counted again", 2000000)]
    assert parts(g["now"], "EARNED")[2:] == [("Dividends declared", -2000000), ("Income tax that is not in the books", 0), ("This dividend, counted again", 2000000)]
    assert limits(g["limits"]) == {"EARNED": 7800000, "SOLVENT": 7990000, "CASH": 2300000}  # the figures of the day of the plan stay as they were
    assert home(w) == [("PAYABLE", "Robin Birch", 1200000), ("PAYABLE", "Sam Cedar", 800000)] and count(w, "tfai_entry") == entries
    # a further plan finds the declared dividend among the debts
    assert get(w)["limits"]["possible"] == 0 and get(w)["limits"]["failed"] == ["CASH"]


# 17.32, the day of the resolution; F-526
def test_a_limit_that_is_passed_on_the_day_of_the_resolution_is_said_and_a_person_decides(dvd):
    w = rich(new(dvd, "DVL", *PAIR))
    d = accepted(w)
    on(w, 10, 2)
    spend(w, "2026-10-02", "18000.00")
    signed = {"declared": "2026-10-02", "source": str(paper(w, "resolution.pdf"))}
    says = "On this day only 5,000.00 was possible. Talk to the CPA, or confirm that the resolution is entered as it was signed."
    assert faults(step(w, "DECLARE", d, values=signed)) == {"anyway": says} and (one(w, d)["now"]["possible"], one(w, d)["now"]["enough"]) == (500000, False)
    assert faults(step(w, "DECLARE", d, values={**signed, "anyway": "NO"})) == {"anyway": says}
    assert step(w, "DECLARE", d, values={**signed, "declared": "2026-10-01"})["outcome"] == "RECORDED"  # the day before the money was there
    d = one(w, d)
    assert (d["stage"], d["declared_on"]) == ("DECLARED", "2026-10-01")
    # withdrawn: the register and the entry go with it, and the next one is entered all the same
    assert faults(step(w, "WITHDRAW", d)) == {"reason": "Enter the reason, at least 3 characters."}
    gone = did(step(w, "WITHDRAW", d, reason="Signed with a wrong amount"))
    assert (gone["stage"], register(w, "DIVIDEND"), last(w, d["entry_no"])[1], balance(w, OWED, "Dividends")) == ("WITHDRAWN", [], "VOID", 0)
    did(step(w, "PROPOSE", values={"amount": "4000.00"}))
    assert [(p["no"], p["stage"]) for p in get(w)["plans"]] == [(2, "OFFERED"), (1, "WITHDRAWN")]


# 17.33, the day of the resolution: two eligible dividends were accepted one after the other, and the pool is enough for the first one only; F-526
def test_the_pool_is_counted_again_when_a_second_eligible_dividend_is_declared(dvd):
    w = rich(new(dvd, "DVO", *PAIR))
    put(w, "TAX_BALANCE", type="GRIP", day="2025-12-31", amount="12000.00", status="CONFIRMED_BY_CPA")
    a, b = (accepted(w, "8000.00", designation="ELIGIBLE") for _ in range(2))
    c = accepted(w, "1000.00")
    declared(w, a)  # the pool is enough: nothing is asked
    declared(w, c)  # not eligible: it takes nothing from the pool and asks nothing
    assert get(w)["grip"] == 400000
    signed = {"declared": "2026-10-01", "source": str(paper(w, "resolution.pdf"))}
    pool, end = "The general rate income pool (GRIP) covers only 4,000.00 of this eligible dividend.", " Talk to the CPA, or confirm that the resolution is entered as it was signed."
    lines = len(register(w, "DIVIDEND"))
    assert faults(step(w, "DECLARE", b, values=signed)) == faults(step(w, "DECLARE", b, values={**signed, "anyway": "NO"})) == {"anyway": pool + end}
    assert (one(w, b)["stage"], len(register(w, "DIVIDEND")), get(w)["grip"]) == ("PROPOSED", lines, 400000)
    # a limit that is passed on the same day stands before it, in one sentence of the same field
    on(w, 10, 2)
    spend(w, "2026-10-02", "18000.00")
    assert faults(step(w, "DECLARE", b, values={**signed, "declared": "2026-10-02"})) == {"anyway": "On this day only 0.00 was possible. " + pool + end}
    # a person confirms what was signed; the pool then shows what the CPA has to look at
    assert step(w, "DECLARE", b, values={**signed, "anyway": "YES"})["outcome"] == "RECORDED"
    assert (one(w, b)["stage"], len(register(w, "DIVIDEND")), get(w)["grip"]) == ("DECLARED", lines + 2, -400000)
    assert faults(step(w, "PROPOSE", values={"amount": "1.00", "designation": "ELIGIBLE"})) == {"amount": "No dividend is possible today."}
    on(w, 10, 1)  # the day before, with the money still in the bank: now the pool alone refuses, and it is named as 0.00 and not as an amount below it
    assert faults(step(w, "PROPOSE", values={"amount": "1.00", "designation": "ELIGIBLE"})) == {"designation": "At most 0.00 can be an eligible dividend, the balance of the general rate income pool (GRIP)."}


# ---------------------------------------------------------------- 4. what a wrong field says (R-277)
# F-514, F-522, F-523, F-524, F-526 and F-527
def test_every_field_of_a_plan_and_of_the_resolution_says_what_is_wrong(dvd):
    w = rich(new(dvd, "DVM", *PAIR))
    amount, sin = "Enter an amount from 0.00 to 999,999,999.99.", "A social insurance number does not belong here."
    for given, want in (
            ({"amount": ""}, {"amount": "Enter an amount above 0.00."}), ({"amount": "0"}, {"amount": "Enter an amount above 0.00."}), ({"amount": "much"}, {"amount": amount}), ({"amount": "1.234"}, {"amount": "Enter an amount with at most 2 decimals."}),
            ({"amount": "23000.01"}, {"amount": "At most 23,000.00 is possible today."}), ({"months": "0"}, {"months": "Enter 1 to 12 months."}), ({"months": "1.5"}, {"months": "Enter 1 to 12 months."}),
            ({"value": "x"}, {"value": amount}), ({"value": "200000"}, {"value": "The value is above the assets in the books, 134,900.00. Enter a lower value or nothing."}),
            ({"class": "C" * 61}, {"class": "At most 60 characters; 61 were typed."}), ({"class": "Shares of 046 454 286"}, {"class": sin}), ({"designation": "CAPITAL"}, {"designation": "Choose an entry of the list."}),
            ({"pay_day": ""}, {"pay_day": "Enter the day of payment."}), ({"pay_day": "15/10/2026"}, {"pay_day": "Enter a day in the form 2026-07-15."}), ({"pay_day": "2026-09-30"}, {"pay_day": "The day of payment cannot lie in the past."}),
            ({"pay_day": "2027-10-02"}, {"pay_day": "This day is too far ahead. Choose a day up to 2027-10-01."}), ({"sure": ""}, {"sure": "Confirm that the assets could be sold for at least this value."}),
            ({"sure": "NO"}, {"sure": "Confirm that the assets could be sold for at least this value."}), ({"sure": "maybe"}, {"sure": "Choose yes or no."})):
        got = faults(step(w, "ACCEPT", values=plan(**{"amount": "20000.00", **given})))
        assert {k: v for k, v in got.items() if k in want} == want and set(got) <= {*want, "sure"}, (given, got)
    rules = {f["field"]: f["rule"] for f in step(w, "ACCEPT", values={"amount": "0", "months": "0", "value": "x", "class": "C" * 61, "designation": "CAPITAL", "pay_day": "soon", "sure": "NO"})["faults"]}
    assert rules == {"amount": "F-514", "months": "F-514", "value": "F-514", "class": "F-522", "designation": "F-523", "pay_day": "F-524", "sure": "F-527"}
    assert get(w)["plans"] == []  # a faulty form leaves nothing behind
    d = accepted(w)
    on(w, 10, 5)
    ok = {"declared": "2026-10-05", "source": str(paper(w, "resolution.pdf"))}
    for given, want in (
            ({"declared": ""}, {"declared": "Enter the day of the signed resolution."}), ({"declared": "today"}, {"declared": "Enter a day in the form 2026-07-15."}), ({"declared": "2026-10-06"}, {"declared": "The day of the resolution cannot lie in the future."}),
            ({"declared": "2025-12-31"}, {"declared": "The books of 2025 are not kept here. Choose a day from 2026-01-01."}), ({"source": ""}, {"source": "Choose the file with the signed resolution."}),
            ({"source": str(uuid.uuid4())}, {"source": "Choose the file with the signed resolution."}), ({"pay_day": "2026-10-04"}, {"pay_day": "The day of payment cannot lie before the day of the resolution."}),
            ({"pay_day": "x"}, {"pay_day": "Enter a day in the form 2026-07-15."}), ({"anyway": "perhaps"}, {"anyway": "Choose yes or no."})):
        r = step(w, "DECLARE", d, values={**ok, **given})
        assert faults(r) == want and {f["rule"] for f in r["faults"]} == {"F-524" if "pay_day" in want else "F-526"}, given
    assert faults(step(w, "DECLARE", d, values=ok, reason="x")) == {"reason": "Enter the reason, at least 3 characters."}
    assert untouched(w)[1] == [] and one(w, d)["stage"] == "PROPOSED"
    # what no field can correct
    for p, want in (({"action": "PAY"}, ("E-INPUT", "action")), ({"action": "ACCEPT", "values": plan()}, ("E-INPUT", "new_id")), ({"action": "ACCEPT", "new_id": "x", "values": plan()}, ("E-INPUT", "new_id")), ({"action": "DECLARE", "values": ok}, ("E-INPUT", "id")),
                    ({"action": "DECLARE", "id": d["id"], "values": ok}, ("E-INPUT", "version_no")), ({"action": "DECLARE", "id": str(uuid.uuid4()), "version_no": 1, "values": ok}, ("E-NOT-FOUND", "id")),
                    ({"action": "DECLARE", "id": d["id"], "version_no": d["version_no"], "values": {**ok, "amount": "1.00"}}, ("E-INPUT", "amount"))):
        assert no(call(w, DO, **p)) == want, p
    assert no(call(w, GET, id=str(uuid.uuid4()))) == ("E-NOT-FOUND", "id")


# 15.26
def test_a_reviewed_year_asks_a_reason_and_a_closed_year_refuses(dvd):
    w = rich(new(dvd, "DVN", *PAIR))
    d = accepted(w)
    reviewed(w)
    source = str(paper(w, "resolution.pdf"))
    why = "The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters."
    assert faults(step(w, "DECLARE", d, values={"declared": "2026-10-01", "source": source})) == {"reason": why} and review(w)[0] == "REVIEWED"
    d = did(step(w, "DECLARE", d, values={"declared": "2026-10-01", "source": source}, reason="Signed after the review"))
    assert (d["stage"], review(w)) == ("DECLARED", ("WITHDRAWN", "Signed after the review"))
    lock(w, "2026-01-01", "2026-12-31")
    a = get(w)
    assert a["stop"].startswith("The year 2026 is closed.") and "limits" not in a and [p["stage"] for p in a["plans"]] == ["DECLARED"] and "now" not in one(w, d)
    assert faults(step(w, "PROPOSE", values={}))["amount"].startswith("The year 2026 is closed.")
    r = step(w, "WITHDRAW", d, reason="Too late")
    assert (r["code"], r["period_end"]) == ("E-YEAR-LOCKED", "2026-12-31") and last(w, d["entry_no"])[1] == "POSTED"


# ---------------------------------------------------------------- 5. who may do what (R-276)
# 16.25, 17.33
def test_only_the_holder_accepts_and_the_user_of_a_cpa_sees_nothing_of_it(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "dvw")
    inst = w["inst"]
    year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w["K1"]])[0][0]
    inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["K1"], me(w, "ada")["id"], year])
    offer = {"action": "PROPOSE", "values": {}}
    a = by(w, "ada", GET, "K1")
    assert (a["holder"], "held" in a, a["plans"]) == (True, False, [])
    b = by(w, "uma", GET, "K1")
    assert b["held"] is True and not {"limits", "plans", "people", "form", "others"} & set(b) and by(w, "uma", GET, "K2")["code"] == "E-NOT-FOUND"
    for co in ("K1", "K2"):
        assert by(w, "uma", DO, co, **offer, new_id=str(uuid.uuid4()))["code"] == "E-AUTH-ROLE", co
    # the CPA and the AI of the CPA have the right: what stops them is the company, in which nothing was earned
    for who in (by, ai):
        r = who(w, "ada", DO, "K1", **offer, new_id=str(uuid.uuid4()))
        assert r["code"] == "E-FIELDS" and "amount" in {f["field"] for f in r["faults"]}, r
    # books that are not kept here: the page says so, and no plan is made
    a = by(w, "ada", GET, "K2")
    assert a["stop"] == "The books of this company are not kept here. A plan needs them." and "limits" not in a
    r = by(w, "ada", DO, "K2", **offer, new_id=str(uuid.uuid4()))
    assert (r["code"], r["reason"]) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS")
    # an added CPA may propose, but accepting is for the holder: the right is asked before anything else
    assert by(w, "admin", "cpa_add", "O1", gmail=GMAIL["ben"], name=NAME["ben"])["ok"]
    sign_in(w, "ben")
    assert by(w, "ben", GET, "O1")["holder"] is False and by(w, "ben", DO, "O1", **offer, new_id=str(uuid.uuid4()))["code"] == "E-BOOK-SOURCE"
    assert by(w, "ben", DO, "O1", action="ACCEPT", new_id=str(uuid.uuid4()), values=plan())["code"] == "E-AUTH-ROLE"
    assert by(w, "admin", DO, "O1", action="ACCEPT", new_id=str(uuid.uuid4()), values=plan())["code"] == "E-BOOK-SOURCE"
