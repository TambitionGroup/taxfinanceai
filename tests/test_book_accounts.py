# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the accounts of the own books, and every bank and card account against its last statement (banking 0068: books_run.sql; R-267; criteria 15.27,
15.28 and 17.11; field rules F-507 and F-508): an account below another one takes over its group and its CRA code, another code needs a reason, an account with a balance is
not archived; what no statement shows yet, what is not in the books yet, and the difference that is left and that keeps the year from being marked as reviewed. The
pages have their tests in worker/test/accounts.test.mjs. Every name, number and amount is made up; every expected value is worked out here by hand."""
import itertools
import json
import re
import uuid
from pathlib import Path

import pytest

from .b19_world import Books
from .platform_world import platform
from .test_bill_papers import acc
from .test_ledger_book import bank, cr, dr, no_post
from .test_rights import by, me
from .test_sale_papers import NOW, count, own_year
from .test_settle_papers import company, confirm, last, line, money
from .test_trade_records import call, faults
from .test_transactions import act, enter, no, out, part, rec, say, says
from .test_wp01_settings import account
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp11_calendar import step as run
from .test_wp13_invoices import web
from .test_wp15_registers import made

WHY = "Enter the reason, at least 3 characters."
SAME = "Choose an account of the same group."
GROUP = "Choose the group of the account."


@pytest.fixture(scope="module")
def abk(tmp_path_factory, bootstrapped):
    """The installation of these tests; every test has a company of its own whose books of 2026 are kept here and whose books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "abk", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    own_year(w)
    return w


def lay(w, name, above=None, reason=None, **values):
    """A new account as the page sends it; the raw answer."""
    return call(w, "book_account_do", action="ADD", new_id=str(uuid.uuid4()), values={"name": name, **({"parent": acc(w, above)} if above else {}), **values}, **({"reason": reason} if reason else {}))


def did(r):
    assert r.get("outcome") == "RECORDED", r
    return r["account"]


def turn(w, action, a, **p):
    return call(w, "book_account_do", **{"action": action, "id": a["id"], "version_no": a["version_no"], **p})


def listed(w, **p):
    return web(w, "book_account_list", **p)


def one(w, name):
    return listed(w, id=acc(w, name))["account"]


def form(w, **p):
    return listed(w, view="FORM", **p)


def many(w):
    return count(w, "tfai_chart_account"), count(w, "tfai_chart_account_version")


# ---------------------------------------------------------------- 1. accounts (R-267)
# 15.27
def test_an_account_below_another_one_takes_over_its_group_and_its_code(abk):
    w = company(abk, "ACA")
    p = {"action": "ADD", "new_id": str(uuid.uuid4()), "values": {"name": " Printer   ink ", "parent": acc(w, "Office")}}
    a = did(call(w, "book_account_do", **p))
    assert [a[k] for k in ("id", "name", "group", "code", "origin", "state", "version_no")] == [p["new_id"], "Printer ink", "EXPENSE", "8810", "PERSON", "ACTIVE", 1] and a["parent"]["name"] == "Office"
    assert [(v["version_no"], v["code"], v["reason"]) for v in a["versions"]] == [(1, "8810", "Account added.")] and [x["name"] for x in one(w, "Office")["below"]] == ["Printer ink"]
    before = many(w)
    assert call(w, "book_account_do", **p)["outcome"] == "UNCHANGED" and many(w) == before
    # a code of another group is refused with the reason, whatever the person writes beside it
    assert faults(lay(w, "Petty cash box", "Office", code="1002", reason="It is money")) == {"code": "1002 is an asset code. The group is Costs."}
    assert faults(lay(w, "Petty cash box", "Office", code="1002")) == {"code": "1002 is an asset code. The group is Costs.", "reason": WHY}
    # another code of the same group is possible, with a reason that stays on the account
    assert faults(lay(w, "Meals for guests", "Office", code="8523")) == {"reason": WHY}
    a = did(lay(w, "Meals for guests", "Office", code="8523", reason="The CRA has a code for meals"))
    assert (a["group"], a["code"], a["versions"][0]["reason"]) == ("EXPENSE", "8523", "The CRA has a code for meals")
    # an account with a balance is not archived; an income of 20.00 is shown as 20.00 and not as a minus
    enter(w, "OUT", out(w, "2026-06-10", "50.00", part(w, "Repairs")))
    enter(w, "IN", {"day": "2026-06-11", "account": money(w), "amount": "20.00", "what": "Desk rent", "parts": [part(w, "Rent received")]})
    before = many(w)
    for name, much in (("Repairs", "50.00"), ("Rent received", "20.00")):
        x = one(w, name)
        r = turn(w, "ARCHIVE", x)
        assert (r["code"], r["reason"], r["number"], x["kept"]) == ("E-ACCOUNT-USED", "BALANCE", much, {"reason": "BALANCE", "number": much})
    assert many(w) == before


def test_every_field_of_an_account_names_its_own_fault_in_the_form_and_in_the_call(abk):
    w = company(abk, "ACB")
    office, before = acc(w, "Office"), many(w)
    new = {"name": "New one", "group": "EXPENSE"}
    code = lambda c, **k: {**new, "code": c, **k}
    digits, total, none = "A CRA code has four digits.", "The code {} is a total of the CRA. Choose the code of one account.", "The list of the CRA has no account with the code {}."
    table = [
        ({}, None, {"name": "Enter the name of the account.", "group": GROUP}),
        ({**new, "name": "   "}, None, {"name": "Enter the name of the account."}),
        ({**new, "name": "x" * 81}, None, {"name": "At most 80 characters; 81 were typed."}),
        ({**new, "name": "SIN 046 454 286"}, None, {"name": "A social insurance number does not belong here."}),
        ({**new, "name": "office"}, None, {"name": "There is an account with this name already."}),
        ({**new, "group": 5}, None, {"group": "A text is expected."}),
        ({"name": "New one"}, None, {"group": GROUP}),
        ({"name": "New one", "group": "COSTS"}, None, {"group": GROUP}),
        ({"name": "New one", "parent": str(uuid.uuid4())}, None, {"parent": SAME}),
        ({"name": "New one", "parent": "Office"}, None, {"parent": SAME}),
        ({"name": "New one", "parent": office, "group": "INCOME"}, None, {"parent": SAME}),
        ({"name": "New one", "parent": office, "code": "8523"}, "ab", {"reason": WHY}),
        *[(code(c), None, {"code": digits}) for c in ("12", "88101", "88a0")],
        *[(code(c), None, {"code": total.format(c)}) for c in ("9368", "9999", "2599")],
        *[(code(c), None, {"code": none.format(c)}) for c in ("0999", "5000", "9950")],
        (code("1002"), None, {"code": "1002 is an asset code. The group is Costs."}),
        (code("2620"), None, {"code": "2620 is a liability code. The group is Costs."}),
        (code("3500"), None, {"code": "3500 is an equity code. The group is Costs."}),
        (code("8000"), None, {"code": "8000 is an income code. The group is Costs."}),
        (code("8810", group="ASSET"), None, {"code": "8810 is a cost code. The group is Assets."}),
        (code("8810", group="LIABILITY"), None, {"code": "8810 is a cost code. The group is Liabilities."}),
        (code("8810", group="EQUITY"), None, {"code": "8810 is a cost code. The group is Equity."}),
        (code("8810", group="INCOME"), None, {"code": "8810 is a cost code. The group is Income."}),
    ]
    for values, reason, want in table:
        p = {"values": values, **({"reason": reason} if reason else {})}
        assert says(form(w, **p)["faults"]) == faults(call(w, "book_account_do", action="ADD", new_id=str(uuid.uuid4()), **p)) == want, values
    # what is no field of the form is refused as such
    for p, want in (({"action": "FORGET"}, ("E-INPUT", "action")), ({"action": "ADD", "values": new}, ("E-INPUT", "new_id")), ({"action": "CHANGE", "id": str(uuid.uuid4()), "version_no": 1, "values": new}, ("E-NOT-FOUND", "id"))):
        assert no(call(w, "book_account_do", **p)) == want
    for p, want in (({"view": "TABLE"}, ("E-INPUT", "view")), ({"state": "GONE"}, ("E-INPUT", "state")), ({"group": "COSTS"}, ("E-INPUT", "group")), ({"view": "RECORD"}, ("E-INPUT", "id")), ({"id": str(uuid.uuid4())}, ("E-NOT-FOUND", "id"))):
        assert no(call(w, "book_account_list", **p)) == want
    assert many(w) == before
    # the empty form below an account shows what the new one would take over, and names no fault before something was typed
    f = form(w, parent=office)
    assert (f["form"]["group"], f["form"]["code"], f["form"]["parent"], f["asks"], f["faults"]) == ("EXPENSE", "8810", office, False, [])
    offered = {x["name"] for x in f["parents"]}
    assert {"Office", "Insurance", "Common shares"} <= offered and not offered & {"Chequing", "Corporate card", "To be clarified", "Retained earnings"}
    assert next(x for x in f["codes"] if x["code"] == "8690")["group"] == "EXPENSE" and len({x["code"] for x in f["codes"]}) == len(f["codes"])
    # five levels at most
    names = ["Office", "Level two", "Level three", "Level four", "Level five"]
    for above, name in itertools.pairwise(names):
        assert did(lay(w, name, above))["code"] == "8810"
    assert faults(lay(w, "Level six", "Level five")) == {"parent": SAME} and "Level five" not in {x["name"] for x in form(w)["parents"]}


def test_a_change_of_name_place_or_code_keeps_every_version(abk):
    w = company(abk, "ACC", usd=True)
    office = one(w, "Office")
    did(lay(w, "Printer ink", "Office"))
    did(lay(w, "Blue ink", "Printer ink"))
    did(lay(w, "Meals for guests", "Office", code="8523", reason="The CRA has a code for meals"))
    # another code goes on to the accounts below that had the same one; the one with a code of its own keeps it
    assert faults(turn(w, "CHANGE", office, values={"code": "8811"})) == {"reason": WHY}
    r = turn(w, "CHANGE", office, values={"code": "8811"}, reason="Stationery has its own line")
    assert (did(r)["code"], r["followed"], r["account"]["names"], r["account"]["version_no"]) == ("8811", ["Printer ink", "Blue ink"], office["names"], office["version_no"] + 1)
    assert [(one(w, n)["code"], one(w, n)["versions"][0]["reason"]) for n in ("Printer ink", "Blue ink", "Meals for guests")] == [("8811", "Stationery has its own line")] * 2 + [("8523", "The CRA has a code for meals")]
    # another name: the names in Chinese belonged to the old one
    r = turn(w, "CHANGE", r["account"], values={"name": "Office and paper"})
    assert (did(r)["name"], r["account"].get("names"), r["account"]["versions"][0]["reason"], r["followed"]) == ("Office and paper", None, "Name changed.", [])
    assert [v["name"] for v in r["account"]["versions"]][:2] == ["Office and paper", "Office"]
    same = turn(w, "CHANGE", r["account"], values={"name": "Office and paper", "code": "8811"})
    assert (same["outcome"], same["account"]["version_no"]) == ("UNCHANGED", r["account"]["version_no"])
    # the page was open while somebody changed the account
    x = turn(w, "CHANGE", office, values={"name": "Paper"})
    assert (x["code"], x["version_no"]) == ("E-STATE-TRANSITION", r["account"]["version_no"])
    # the group stays when entries, accounts below or the program itself depend on it
    other = {"values": {"group": "INCOME", "code": "8230"}, "reason": "It is an income"}
    did(lay(w, "Fire insurance", "Insurance"))
    enter(w, "OUT", out(w, "2026-06-10", "10.00", part(w, "Travel")))
    for name, why in (("Travel", "The account has entries. Its group stays."), ("Insurance", "There are accounts below this one. Its group stays."), ("Wages", "The program uses this account. Its group stays.")):
        assert faults(turn(w, "CHANGE", one(w, name), **other)) == {"group": why}
    kiosk = did(lay(w, "Kiosk", group="EXPENSE", code="8810"))
    assert faults(turn(w, "CHANGE", kiosk, values=other["values"])) == {"reason": WHY}
    kiosk = did(turn(w, "CHANGE", kiosk, **other))
    assert (kiosk["group"], kiosk["code"]) == ("INCOME", "8230")
    # below another account it takes over the code of that one; that is another code, so the reason is asked for
    move = {"values": {"parent": acc(w, "Rent received")}}
    assert faults(turn(w, "CHANGE", kiosk, **move)) == {"reason": WHY}
    kiosk = did(turn(w, "CHANGE", kiosk, **move, reason="It is let to a neighbour"))
    assert (kiosk["code"], kiosk["parent"]["name"]) == ("8140", "Rent received")
    # out of its place again the code stays; nothing stands below itself
    ink = did(turn(w, "CHANGE", one(w, "Printer ink"), values={"parent": ""}))
    assert ("parent" in ink, ink["group"], ink["code"], ink["versions"][0]["reason"]) == (False, "EXPENSE", "8811", "Account changed.")
    for below in ("Printer ink", "Blue ink"):
        assert faults(turn(w, "CHANGE", ink, values={"parent": acc(w, below)})) == {"parent": SAME}
    # an account in another currency has no code until a person gives it one: that is no change that needs a reason
    us = one(w, "US account")
    assert (us.get("code"), listed(w)["counts"]["NO_CODE"]) == (None, 1)
    assert did(turn(w, "CHANGE", us, values={"code": "1002"}))["code"] == "1002" and listed(w)["counts"]["NO_CODE"] == 0


def test_an_account_is_archived_at_nil_and_can_be_used_again(abk):
    w = company(abk, "ACD")
    # what the program needs, what has accounts below it
    did(lay(w, "Fire insurance", "Insurance"))
    for name, why in (("To be clarified", "NEEDED"), ("Retained earnings", "NEEDED"), ("Chequing", "NEEDED"), ("Insurance", "BELOW")):
        assert no(turn(w, "ARCHIVE", one(w, name))) == ("E-ACCOUNT-USED", why) and one(w, name)["kept"] == {"reason": why}
    a = did(lay(w, "Printer ink", "Office"))
    e = enter(w, "OUT", out(w, "2026-06-10", "15.00", {"account": a["id"]}))
    assert no(turn(w, "ARCHIVE", a)) == ("E-ACCOUNT-USED", "BALANCE")
    act(w, e, "VOID", reason="It was never bought")
    assert (one(w, "Printer ink").get("kept"), one(w, "Printer ink")["used"]) == (None, True)
    x = turn(w, "ARCHIVE", {**a, "version_no": 9})
    assert (x["code"], x["version_no"]) == ("E-STATE-TRANSITION", 1)
    b = did(turn(w, "ARCHIVE", a, reason="Bought with the paper now"))
    assert (b["state"], b["version_no"], b["versions"][0]["reason"]) == ("ARCHIVED", 2, "Bought with the paper now")
    assert turn(w, "ARCHIVE", a)["outcome"] == "UNCHANGED"
    # it leaves the list and takes no entry; what it was stays readable
    assert ([x["name"] for x in listed(w, state="ARCHIVED")["accounts"]], "Printer ink" in {x["name"] for x in listed(w)["accounts"]}) == (["Printer ink"], False)
    assert (listed(w)["counts"]["ARCHIVED"], len(listed(w, state="ALL")["accounts"])) == (1, listed(w)["counts"]["ACTIVE"] + 1)
    assert faults(say(w, "OUT", out(w, "2026-06-10", "15.00", {"account": a["id"]}))) == {"parts_1_account": "Choose an account."}
    assert no_post(w, kind="JOURNAL", date="2026-06-10", description="Ink", lines=[dr(a["id"], "1.00"), cr(acc(w, "Office"), "1.00")])[0] == "E-ACCOUNT-ARCHIVED"
    assert no(turn(w, "CHANGE", b, values={"name": "Ink"})) == ("E-ACCOUNT-ARCHIVED", "id")
    assert faults(lay(w, "Red ink", parent=a["id"])) == {"parent": SAME}
    # the name was given to another account in the meantime
    c = did(lay(w, "printer INK", "Office"))
    assert no(turn(w, "RESTORE", b)) == ("E-ACCOUNT-NAME", "name")
    did(turn(w, "ARCHIVE", c))
    b = did(turn(w, "RESTORE", b))
    assert (b["state"], b["version_no"], b["versions"][0]["reason"], turn(w, "RESTORE", b)["outcome"]) == ("ACTIVE", 3, "Account in use again.", "UNCHANGED")
    enter(w, "OUT", out(w, "2026-06-10", "15.00", {"account": b["id"]}))


def test_the_list_shows_balances_groups_and_codes_of_one_year(abk):
    w = company(abk, "ACE")
    did(lay(w, "Printer ink", "Office"))
    enter(w, "OUT", out(w, "2026-06-10", "55.00", part(w, "Office", "40.00"), part(w, "Printer ink")))
    enter(w, "OUT", out(w, "2026-06-12", "3.00", part(w, "Office")))
    enter(w, "IN", {"day": "2026-06-11", "account": money(w), "amount": "20.00", "what": "Desk rent", "parts": [part(w, "Rent received")]})
    r = listed(w, fiscal_year=2026)
    a = {x["name"]: x for x in r["accounts"]}
    # 40.00 + 3.00 on Office, 15.00 below it; 20.00 in, 58.00 out
    assert [(a[n]["balance_minor"], a[n].get("whole_minor"), a[n]["entries"], a[n]["depth"]) for n in ("Office", "Printer ink", "Rent received", "Chequing", "Insurance")] == \
        [(4300, 5800, 2, 0), (1500, None, 1, 1), (2000, None, 1, 0), (-3800, None, 3, 0), (0, None, 0, 0)]
    assert {g["group"]: g["balance_minor"] for g in r["groups"]} == {"ASSET": -3800, "LIABILITY": 0, "EQUITY": 0, "INCOME": 2000, "EXPENSE": 5800}
    assert sum(g["count"] for g in r["groups"]) == r["counts"]["ACTIVE"] == len(r["accounts"]) and r["counts"]["NO_CODE"] == 0
    # by group, then by code; an account below another one follows it at once
    names = [x["name"] for x in r["accounts"]]
    assert names.index("Printer ink") == names.index("Office") + 1 and [g for i, g in enumerate(x["group"] for x in r["accounts"]) if i == 0 or g != r["accounts"][i - 1]["group"]] == ["ASSET", "LIABILITY", "EQUITY", "INCOME", "EXPENSE"]
    codes = [x["code"] for x in r["accounts"] if x["group"] == "INCOME" and x["depth"] == 0]
    assert codes == sorted(codes)
    # found by words, by the code and by the Chinese name; one group alone
    found = lambda **p: [x["name"] for x in listed(w, **p)["accounts"]]
    assert (found(q="INK"), found(q="8810"), found(q="nothing like it")) == (["Printer ink"], ["Office", "Printer ink"], [])
    assert "Office" in found(q=a["Office"]["names"]["zh-Hans"]) and {x["group"] for x in listed(w, group="EQUITY")["accounts"]} == {"EQUITY"}
    assert (r["year"]["fiscal_year"], r["year"]["own"], r["own_books"], r["may"], r.get("outside")) == (2026, True, True, True, None)
    # the books of 2025 are kept in Wave: nothing of this year is counted there
    old = listed(w, fiscal_year=2025)
    assert (old["year"]["own"], old["outside"], {x["balance_minor"] for x in old["accounts"]}) == (False, [], {0})
    x = listed(w, id=a["Office"]["id"], fiscal_year=2026)["account"]
    assert (x["balance_minor"], x["entries"], x["used"], x["kept"]) == (4300, 2, True, {"reason": "BELOW"})


# 17.11: an account that belongs into no line of the return
def test_an_account_is_left_out_of_the_return_on_purpose_and_says_why(abk):
    w = company(abk, "ACP")
    why = "Nothing of it is a cost of the business"
    a = did(lay(w, "Private part of the phone", group="EXPENSE", code="8810"))
    did(lay(w, "Private calls", "Private part of the phone"))
    for values, reason, want in (({"left_out": "MAYBE"}, None, {"left_out": "Choose yes or no."}), ({"left_out": 5}, None, {"left_out": "A text is expected."}), ({"left_out": "YES"}, None, {"reason": WHY}),
                                 ({"left_out": "YES", "code": "8810"}, why, {"left_out": "An account with a CRA code is not left out. Clear the code or this mark."})):
        p = {"values": values, **({"reason": reason} if reason else {})}
        assert says(form(w, id=a["id"], **p)["faults"]) == faults(turn(w, "CHANGE", a, **p)) == want, values
    x = turn(w, "CHANGE", a, values={"left_out": "YES"}, reason=why)
    a = did(x)
    assert (a.get("code"), a["left_out"], a["versions"][0]["left_out"], "left_out" in a["versions"][1], a["versions"][0]["reason"], x["followed"]) == (None, True, True, False, why, ["Private calls"])
    assert turn(w, "CHANGE", a, values={"left_out": "YES", "code": ""})["outcome"] == "UNCHANGED"
    # it is no account whose code is missing, in the list as little as in the review of the year
    enter(w, "OUT", out(w, "2026-06-10", "15.00", part(w, "Private part of the phone")))
    assert {x["name"] for x in listed(w)["accounts"] if x.get("left_out")} == {"Private part of the phone", "Private calls"}
    assert listed(w)["counts"]["NO_CODE"] == 0 and "ACCOUNT_WITHOUT_CODE" not in points(w)
    # without the mark the code is missing; a code ends the mark by itself
    a = did(turn(w, "CHANGE", a, values={"left_out": ""}))
    assert ("left_out" in a, listed(w)["counts"]["NO_CODE"], points(w)["ACCOUNT_WITHOUT_CODE"]) == (False, 1, 1)
    a = did(turn(w, "CHANGE", a, values={"left_out": "YES"}, reason=why))
    a = did(turn(w, "CHANGE", a, values={"code": "8810"}))
    assert ("left_out" in a, a["code"], listed(w)["counts"]["NO_CODE"]) == (False, "8810", 0)


# ---------------------------------------------------------------- 2. every account against its last statement (R-267)
def check(w, **p):
    return web(w, "book_check", fiscal_year=2026, **p)


def row(w, name="Chequing", **p):
    return next(a for a in check(w, **p)["accounts"] if a["name"] == name)


def sums(r):
    """The state, the statement, the books, what no statement shows, what is not in the books, and the difference."""
    return (r["state"], r.get("balance_minor"), r["books_minor"], r["open_minor"], r["waits_minor"], r.get("difference_minor"))


def points(w):
    """What keeps the year 2026 from being marked as reviewed."""
    r = call(w, "year_review_set", act="REVIEWED", fiscal_year=2026)
    assert r["code"] == "E-REVIEW-OPEN", r
    return {i["code"]: i["count"] for i in r["items"]}


def journal(w, day, amount, debit, credit, what="Typed by hand"):
    return enter(w, "JOURNAL", {"day": day, "what": what, "lines": [{"account": debit, "debit": amount}, {"account": credit, "credit": amount}]})


# 15.28
def test_the_books_agree_with_the_statement_or_the_year_stays_open(abk):
    w = company(abk, "BKA")
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD SALES WEEK 23", "1300.00")], "0.00"))
    paid = enter(w, "OUT", out(w, "2026-06-28", "50.00", part(w, "Office"), what="Stamps"))
    r = row(w)
    assert sums(r) == ("OK", 130000, 125000, -5000, 0, 0) and (r["taken_minor"], r["expected_minor"], r["open_count"], r["old_count"]) == (5000, 130000, 1, 0)
    assert r["open"] == [{"entry_no": paid["no"], "day": "2026-06-28", "kind": "COST", "says": "Stamps", "amount_minor": -5000, "days": 2}] and (r["odd"], r["waits"]) == ([], [])
    assert (r["day"], r["statement_from"], r["statement_to"], r["last4"], r["kind"], r["currency"]) == ("2026-06-30", "2026-06-01", "2026-06-30", "4321", "BANK", "CAD") and "opening" not in r and "stopped" not in r
    # what is dated after the last day of the statement is asked with the next one
    enter(w, "OUT", out(w, "2026-07-05", "7.00", part(w, "Office")))
    assert sums(row(w)) == sums(r)
    # the other direction: a deposit that the bank does not show yet
    act(w, paid, "VOID", reason="It was paid in July")
    enter(w, "IN", {"day": "2026-06-29", "account": money(w), "amount": "50.00", "what": "Cheque of a tenant", "parts": [part(w, "Rent received")]})
    r = row(w)
    assert sums(r) == ("OK", 130000, 135000, 5000, 0, 0) and [(x["says"], x["amount_minor"]) for x in r["open"]] == [("Cheque of a tenant", 5000)] and "BOOKS_DIFFERENCE" not in points(w)
    # one entry of 10.00 too much: the difference is shown, and the year cannot be marked as reviewed
    j = journal(w, "2026-06-15", "10.00", money(w), acc(w, "Other income"))
    before = count(w, "tfai_entry")
    r = row(w)
    assert sums(r) == ("DIFFERENCE", 130000, 136000, 5000, 0, 1000) and r["odd"] == [{"entry_no": j["no"], "day": "2026-06-15", "kind": "JOURNAL", "says": "Typed by hand", "why": "JOURNAL", "amount_minor": 1000}] and "opening" not in r
    p = points(w)
    assert (p["BOOKS_DIFFERENCE"], p["LINES_CLARIFY"]) == (1, 1)
    found = w["inst"].sql("SELECT x FROM tfai_fiscal_period f, jsonb_array_elements(tfai_year_open(f.company_id, f)) x WHERE f.company_id = %s AND f.end_date = '2026-12-31' AND x ->> 'code' = 'BOOKS_DIFFERENCE'", [w["bk"].cid])
    assert [x for x, in found] == [{"code": "BOOKS_DIFFERENCE", "account_id": w["bk"].acct, "name": "Chequing", "amount_minor": 1000, "currency": "CAD", "day": "2026-06-30"}]
    # nothing was balanced away, and no review was stored
    assert (count(w, "tfai_entry"), count(w, "tfai_year_review")) == (before, 0)
    act(w, j, "VOID", reason="It was typed twice")
    assert row(w)["state"] == "OK" and "BOOKS_DIFFERENCE" not in points(w)


def test_an_entry_that_no_statement_shows_for_more_than_sixty_days_is_named(abk):
    w = company(abk, "BKB")
    enter(w, "OUT", out(w, "2026-04-20", "11.00", part(w, "Office")))
    enter(w, "OUT", out(w, "2026-05-01", "12.00", part(w, "Office")))
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD SALES", "100.00")], "0.00"))
    r = row(w)
    # ten days of April, 31 of May and 30 of June are 71; from 1 May on they are 60
    assert sums(r) == ("OK", 10000, 7700, -2300, 0, 0) and (r["open_count"], r["old_count"]) == (2, 1)
    assert [(x["day"], x["days"], x.get("old")) for x in r["open"]] == [("2026-04-20", 71, True), ("2026-05-01", 60, None)]


def test_lines_that_wait_and_an_entry_with_another_amount_are_named(abk):
    w = company(abk, "BKC")
    st = bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD SALES", "300.00"), ("2026-06-09", "WATER WORKS", "-40.00")], "0.00")
    r = row(w)
    assert sums(r) == ("WAITS", 26000, 0, 0, 26000, 0) and (r["waits_count"], r["confirmed_count"], r["expected_minor"]) == (2, 0, 26000)
    assert [(x["line_no"], x["day"], x["says"], x["amount_minor"], x["confirmed"], x["statement_id"]) for x in r["waits"]] == [(1, "2026-06-05", "CARD SALES", 30000, False, st["statement_id"]), (2, "2026-06-09", "WATER WORKS", -4000, False, st["statement_id"])]
    p = points(w)
    assert p["LINES_UNCONFIRMED"] == 1 and not {"BOOKS_DIFFERENCE", "LINES_NOT_BOOKED"} & set(p)
    confirm(w, st)
    assert sums(row(w)) == ("OK", 26000, 26000, 0, 0, 0) and check(w)["clarify"] == 2
    # no page of the program can write another amount than the one of the line; were it so, the entry would be named with both amounts
    n = rec(w, line(w, "CARD SALES"))["no"]
    e = {"entry_no": n, "version_no": last(w, n)[0], "reason": "Typed wrong", "kind": "CLARIFY", "date": "2026-06-05", "description": "CARD SALES", "lines": [dr(money(w), "299.00"), cr(acc(w, "To be clarified"), "299.00")]}
    w["inst"].sql("SELECT tfai_entry_write(%s, %s, %s::jsonb)", [w["bk"].cid, w["bk"].owner["id"], json.dumps(e)])
    r = row(w)
    assert sums(r) == ("DIFFERENCE", 26000, 25900, 0, 0, -100) and [(x["entry_no"], x["why"], x["amount_minor"], x["shown_minor"]) for x in r["odd"]] == [(n, "AMOUNT", 29900, 30000)]


def test_a_card_is_compared_as_its_statement_prints_it(abk):
    w = company(abk, "BKD")
    _, st = csv_import(w["bk"], w["card"], "2026-06-01", "2026-06-30", [("2026-06-03", "PRINTER STORE", "-120.00"), ("2026-06-20", "PAYMENT RECEIVED", "50.00")], "0.00", "70.00")
    assert st["ok"], st
    confirm(w, st)
    enter(w, "OUT", {**out(w, "2026-06-25", "30.00", part(w, "Travel"), what="Train"), "account": money(w, "Corporate card")})
    r = check(w)
    assert [(a["name"], a["kind"]) for a in r["accounts"]] == [("Chequing", "BANK"), ("Corporate card", "CARD")]
    c = r["accounts"][1]
    assert sums(c) == ("OK", 7000, 10000, 3000, 0, 0) and (c["taken_minor"], c["expected_minor"], [(x["says"], x["amount_minor"]) for x in c["open"]]) == (-3000, 7000, [("Train", 3000)])
    # an account without a statement of the year has nothing to be compared with
    b = r["accounts"][0]
    assert sums(b) == ("NO_STATEMENT", None, 0, 0, 0, None) and (b["day"], "expected_minor" in b, "statement_id" in b) == ("2026-07-10", False, False)
    assert [a["name"] for a in check(w, account_id=w["card"])["accounts"]] == ["Corporate card"]
    assert no(call(w, "book_check", fiscal_year=2026, account_id=str(uuid.uuid4()))) == ("E-NOT-FOUND", "account_id")
    assert call(w, "book_check")["code"] == "E-OUTPUT-YEAR"


def test_a_foreign_account_is_compared_in_its_own_currency(abk):
    w = company(abk, "BKE", usd=True)
    w["inst"].bank_rates(("USD", "2026-06-10", "1.37"))
    _, st = csv_import(w["bk"], w["usd"], "2026-06-01", "2026-06-30", [("2026-06-04", "OLD CLIENT", "5.00"), ("2026-06-10", "CONSULTING FEE", "100.00")], "250.00", "355.00")
    assert st["ok"], st
    confirm(w, st)
    # 250.00 stand on the first statement; the line of 4 June has no rate yet and waits
    r = row(w, "US account")
    assert sums(r) == ("WAITS", 35500, 35000, 0, 500, 0) and (r["currency"], r["opening_from"], r["confirmed_count"], r["waits_from"], r["waits_to"]) == ("USD", "STATEMENT", 1, "2026-06-04", "2026-06-04")
    assert points(w)["LINES_NOT_BOOKED"] == 1
    w["inst"].bank_rates(("USD", "2026-06-04", "1.36"))
    assert run(w["inst"], "TICK")["ok"]
    assert sums(row(w, "US account")) == ("OK", 35500, 35500, 0, 0, 0) and "LINES_NOT_BOOKED" not in points(w)
    # money moved between two currencies is on no statement yet, on both sides in the currency of each account
    enter(w, "MOVE", {"day": "2026-06-12", "account": money(w), "to": money(w, "US account"), "amount": "140.00", "to_amount": "100.00"}, separate="YES")
    r = {a["name"]: a for a in check(w)["accounts"]}
    assert sums(r["US account"]) == ("OK", 35500, 45500, 10000, 0, 0) and (r["Chequing"]["open"][0]["amount_minor"], r["US account"]["open"][0]["amount_minor"]) == (-14000, 10000)


def test_a_difference_from_the_start_is_shown_with_its_day_until_the_opening_is_entered(abk):
    w = company(abk, "BKF")
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD SALES", "100.00")], "500.00"))
    r = row(w)
    assert sums(r) == ("DIFFERENCE", 60000, 10000, 0, 0, -50000) and r["opening"] == {"day": "2026-06-01", "statement_minor": 50000, "books_minor": 0, "difference_minor": -50000}
    journal(w, "2026-01-01", "500.00", money(w), acc(w, "Contributed surplus"), "Money of the start")
    r = row(w)
    assert sums(r) == ("OK", 60000, 60000, 0, 0, 0) and "opening" not in r and [(x["says"], x["why"]) for x in r["odd"]] == [("Money of the start", "JOURNAL")]


def test_a_statement_that_does_not_add_up_is_not_compared_with(abk):
    w = company(abk, "BKG")
    bank(w, "2026-05-01", "2026-05-31", [("2026-05-04", "CARD SALES", "10.00")], "0.00", closing="12.00")
    assert (row(w)["state"], row(w)["stopped"]) == ("NO_STATEMENT", 1) and points(w)["STATEMENT_OPEN"] == 1
    # the next one starts with the 12.00 that nobody can explain: the 2.00 stay visible
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "MORE SALES", "20.00")], "12.00"))
    r = row(w)
    assert sums(r) == ("DIFFERENCE", 3200, 2000, 0, 1000, -200) and (r["stopped"], r["statement_from"], r["confirmed_count"]) == (1, "2026-06-01", 0)


def test_a_statement_over_the_turn_of_the_year_counts_only_the_days_of_the_own_books(abk):
    w = company(abk, "BKH")
    confirm(w, bank(w, "2025-12-16", "2026-01-15", [("2025-12-20", "LAST BILL", "-30.00"), ("2026-01-05", "FIRST SALE", "70.00")], "30.00"))
    assert sums(row(w)) == ("OK", 7000, 7000, 0, 0, 0)
    r = web(w, "book_check", fiscal_year=2025)
    assert (r["year"]["own"], r["accounts"]) == (False, [])


def test_an_account_added_later_stands_in_the_books_at_once(abk):
    w = company(abk, "BKJ")
    inst, bk = w["inst"], w["bk"]
    before = many(w)
    # added on the page of the settings
    now = web(w, "settings_get")["accepted"]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], unresolved=[],
                content=dict(now["content"], accounts=[*now["content"]["accounts"], account(str(uuid.uuid4()), last4="6622", alias="Savings")]))["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    # and by the assistant, with the consent of the owner
    new_account(bk, "8801", kind="OTHER_ASSET", institution="Summit Securities", name="Broker")
    assert many(w) == tuple(n + 2 for n in before)
    assert [(a["name"], a["group"], a["code"], a["special"]) for a in (one(w, "Broker"), one(w, "Savings"))] == [("Broker", "ASSET", "1002", "BANK"), ("Savings", "ASSET", "1002", "BANK")]
    assert [(a["name"], a["kind"], a["state"]) for a in check(w)["accounts"]] == [("Broker", "OTHER_ASSET", "NO_STATEMENT"), ("Chequing", "BANK", "NO_STATEMENT"), ("Savings", "BANK", "NO_STATEMENT"), ("Corporate card", "CARD", "NO_STATEMENT")]
    # money can be booked there before any statement is in
    enter(w, "MOVE", {"day": "2026-06-12", "account": money(w), "to": money(w, "Savings"), "amount": "40.00"})
    assert row(w, "Savings")["books_minor"] == 4000


# ---------------------------------------------------------------- 3. who may do what
def test_an_ai_reads_and_only_a_person_changes_an_account(abk):
    w = company(abk, "BKI")
    inst, bk = w["inst"], w["bk"]
    before = many(w)
    assert inst.call(bk.owner, "book_account_do", company_id=bk.cid, action="ADD", new_id=str(uuid.uuid4()), values={"name": "Printer ink", "parent": acc(w, "Office")})["code"] == "E-USER-ACTION-REQUIRED"
    assert inst.ok(bk.owner, "book_account_list", company_id=bk.cid)["accounts"] and inst.ok(bk.owner, "book_check", company_id=bk.cid, fiscal_year=2026)["accounts"]
    assert many(w) == before


def test_a_company_with_its_books_in_wave_changes_no_account_here(abk):
    n = {"inst": abk["inst"], "bk": Books(abk["inst"], "BKW")}
    before = many(n)
    assert no(call(n, "book_account_do", action="ADD", new_id=str(uuid.uuid4()), values={"name": "Printer ink", "group": "EXPENSE"})) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS")
    r = check(n)
    assert (r["own_books"], r["year"]["own"], r["accounts"], listed(n)["own_books"], many(n)) == (False, False, [], False, before)


def test_the_user_of_a_cpa_reads_accounts_and_changes_none(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "abp")
    inst = w["inst"]
    year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w["K1"]])[0][0]
    inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["K1"], me(w, "ada")["id"], year])
    p = lambda: {"action": "ADD", "new_id": str(uuid.uuid4()), "values": {"name": "Printer ink", "group": "EXPENSE", "code": "8810"}}
    assert by(w, "uma", "book_account_do", "K1", **p())["code"] == "E-AUTH-ROLE"
    a = by(w, "ada", "book_account_do", "K1", **p())["account"]
    seen = by(w, "uma", "book_account_list", "K1", q="ink")
    assert (seen["may"], [x["name"] for x in seen["accounts"]]) == (False, ["Printer ink"]) and by(w, "uma", "book_account_list", "K1", id=a["id"])["account"]["code"] == "8810"
    assert by(w, "uma", "book_check", "K1", fiscal_year=2026)["may"] is False
    # another company of the same CPA stays closed to this user
    assert [by(w, "uma", t, "K2", **q)["code"] for t, q in (("book_account_list", {}), ("book_check", {"fiscal_year": 2026}), ("book_account_do", p()))] == ["E-NOT-FOUND", "E-NOT-FOUND", "E-AUTH-ROLE"]


def test_every_name_of_a_standard_account_can_be_written_with_the_fonts_of_the_pages(abk):
    """The pages bring only the characters that they use; a name that comes from the database must be among them."""
    js = (Path(__file__).resolve().parent.parent / "worker" / "src" / "kai_fonts.js").read_text(encoding="utf-8")
    simplified, more = (set(re.search(rf"export const {n} = '([^']*)'", js).group(1)) for n in ("KAI_CHARS", "KAIT_CHARS"))
    names = abk["inst"].sql("SELECT zh_hans, zh_hant FROM tfai_chart_standard()")
    assert len(names) > 60 and {c for a, _ in names for c in a if ord(c) > 127} <= simplified and {c for _, b in names for c in b if ord(c) > 127} <= simplified | more
