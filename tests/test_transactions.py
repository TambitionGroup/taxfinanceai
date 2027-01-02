# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: all transactions on one list, entries by hand (money in, money out, moved between accounts, paid by a person, journal), the purpose of a bank
line, split, merge, take out, many at once, and the proposals of an AI (banking 0068: post_run.sql, with the shared parts of settle_run.sql, settle_act.sql and
bill_run.sql; R-263, R-264, R-265 and the part of R-267 about a reviewed and a closed year; criteria 15.18 to 15.26 and 15.32 to 15.34; field rules F-501 to F-506).
The pages have their tests in worker/test/entry.test.mjs. Every name, number and amount is made up; every expected value is worked out here by hand."""
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta
from decimal import Decimal as D

import pytest

from .b19_world import Books
from .platform_world import platform
from .test_bill_papers import OWED, WAIT, acc, firm, kinds, read, register
from .test_invoice_review import press
from .test_ledger_book import bank, lock
from .test_match_invoices import confirm as pressed
from .test_match_invoices import lst as press_list
from .test_rights import by, me
from .test_sale_papers import NOW, count, own_year
from .test_settle_papers import balance, company, confirm, last, line, money, offers
from .test_trade_records import add, call, faults, registration
from .test_wp02_intake import at
from .test_wp05_chain import csv_import
from .test_wp13_invoices import web
from .test_wp15_registers import made, put
from .test_wp18_gst import lines as boxes

WHY = "Enter the reason, at least 3 characters."
KNOWN = "The purpose of the bank line is known."
STAFF_OWNER = "Company owes the owner"


@pytest.fixture(scope="module")
def txn(tmp_path_factory, bootstrapped):
    """A company registered for the GST/HST whose books of 2026 are kept here, without any bank statement; the books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "txn", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    w["name"] = "CO-INV Synthetic"
    return w


def say(w, kind, values, **p):
    """One new entry by hand as the page sends it; the raw answer."""
    return call(w, "entry_do", **{"action": "RECORD", "kind": kind, "new_id": str(uuid.uuid4()), "values": values, **p})


def did(r):
    assert r.get("outcome") == "RECORDED", r
    return r.get("record")


def enter(w, kind, values, **p):
    return did(say(w, kind, values, **p))


def use(w, says, *parts, kind="OUT", **p):
    """A waiting bank line gets its purpose."""
    return enter(w, kind, {"parts": list(parts)}, line=line(w, says), **p)


def act(w, b, action, **p):
    return call(w, "entry_do", id=b["id"], action=action, **p)


def both(w, action, one, other, **p):
    """Two bank lines, named by their words."""
    return call(w, "entry_do", action=action, line=line(w, one), other=line(w, other), **p)


def lst(w, **p):
    return web(w, "entry_list", **p)


def rec(w, key):
    """The record as its page reads it: by its number, by the entry by hand or by the bank line behind it."""
    return lst(w, id=str(key))["record"]


def form(w, kind=None, **p):
    return web(w, "entry_list", view="FORM", **({"kind": kind} if kind else {}), **p)


def says(x):
    return {f["field"]: f["says"] for f in x}


def part(w, name, amount=None, /, **more):
    return {"account": acc(w, name), **({"amount": amount} if amount else {}), **more}


def out(w, day, amount, *parts, **more):
    return {"day": day, "account": money(w), "amount": amount, "parts": list(parts), **more}


def no(r):
    """Why a step was refused: its code and the first of what it names."""
    assert r.get("ok") is False, r
    return r["code"], r.get("reason") or r.get("field")


def missing(w):
    return {r for r, in w["inst"].sql("SELECT ref FROM tfai_paper_missing(%s) WHERE ref ~ '^(BOOKING|LINE):'", [w["bk"].cid])}


def reviewed(w):
    """The year 2026 marked as reviewed as it stands now; the press "Reviewed" has its own tests."""
    w["inst"].sql("INSERT INTO tfai_year_review (company_id, period_id, act, facts_sha256, shown, acted_by_id, acted_at) SELECT f.company_id, f.id, 'REVIEWED', tfai_year_facts(f.company_id, f), '{}', %s, tfai_clock() "
                  "FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = '2026-12-31'", [w["bk"].owner["id"], w["bk"].cid])


def review(w):
    """The last act of the review of 2026: what it was and its note."""
    return w["inst"].sql("SELECT r.act, r.note FROM tfai_year_review r JOIN tfai_fiscal_period f ON f.company_id = r.company_id AND f.id = r.period_id WHERE r.company_id = %s AND f.end_date = '2026-12-31' ORDER BY r.id DESC LIMIT 1", [w["bk"].cid])[0]


def compared(w, st):
    """The days of two statements overlap: a person compared them and said so; before that no line of the second one can be confirmed."""
    assert w["inst"].web_call(w["bk"].owner, "line_confirm", company_id=w["bk"].cid, statements=[{"statement_id": st["statement_id"], "lines": "1.1.0"}])["reason"] == "STATEMENT_OVERLAP"
    for x, in w["inst"].sql("SELECT id::text FROM tfai_exception WHERE company_id = %s AND subject_type = 'STATEMENT' AND subject_id = %s AND status = 'OPEN'", [w["bk"].cid, st["statement_id"]]):
        w["inst"].ok(w["bk"].owner, "exception_resolve", company_id=w["bk"].cid, exception_id=x, reason="Both statements were compared", evidence="The statements of March and April")
    return st


# ---------------------------------------------------------------- 1. entries by hand (R-263)
# 15.19
def test_the_tax_of_a_cost_counts_only_with_its_invoice(txn):
    w = firm(txn, "TXA")
    a, b = (enter(w, "OUT", out(w, day, "113.00", part(w, "Office", tax="13"), party=add(w, "SUPPLIER", name)["id"])) for name, day in (("Harbour Supplies", "2026-06-10"), ("Inkwell Co.", "2026-06-11")))
    want = [("Chequing", 0, 11300, None), ("Office", 10000, 0, None), ("HST", 1300, 0, "ITC_WAITS")]
    assert last(w, a["no"]) == last(w, b["no"]) == (1, "POSTED", want)
    assert (a["kind"], a["state"], a["amount"], a["currency"], a["hst"], a["paper"], a["party"]["name"], a["account"]["name"]) == ("OUT", "POSTED", "113.00", "CAD", "13.00", "MISSING", "Harbour Supplies", "Chequing")
    assert [(x["n"], x["account_name"], x["amount"], x["net"], x["hst"]) for x in a["parts"]] == [(1, "Office", "113.00", "100.00", "13.00")]
    assert missing(w) == {f"BOOKING:{a['id']}", f"BOOKING:{b['id']}"}
    # the invoice of the first one arrives: it takes the place of the entry by hand, and its tax counts
    src, _ = read(w, "Harbour Supplies", "113.00", "2026-06-10", "HS-1", net="100.00", tax="13.00")
    bill = press(w, src)["bill"]
    assert (bill["outcome"], bill["joined"]) == ("RECORDED", True)
    old = rec(w, a["id"])
    assert (old["state"], old["reason"], last(w, a["no"])[1]) == ("VOID", "The invoice arrived.", "VOID")
    assert last(w, bill["entry_no"])[2] == [("Office", 10000, 0, None), ("HST", 1300, 0, "ITC"), (OWED, 0, 11300, None)]
    assert (balance(w, "Office"), balance(w, "HST"), balance(w, "Chequing"), balance(w, OWED)) == (20000, 2600, -22600, 0)
    assert missing(w) == {f"BOOKING:{b['id']}"}
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    assert boxes(web(w, "gst_prepare", period_end="2026-06-30"), "106") == (1300,)


def test_the_invoice_of_a_bank_line_with_two_purposes_keeps_both(txn):
    w = firm(txn, "TXM")
    s = add(w, "SUPPLIER", "Print Works Ltd.")
    st = bank(w, "2026-06-01", "2026-06-30", [("2026-06-10", "PRINT SHOP 12", "-226.00")], "1000.00")
    confirm(w, st)
    a = enter(w, "OUT", {"party": s["id"], "parts": [part(w, "Office", "113.00", tax="13"), part(w, "Repairs", tax="13")]}, line=line(w, "PRINT SHOP 12"))
    assert last(w, a["no"])[2] == [("Chequing", 0, 22600, None), ("Office", 10000, 0, None), ("Repairs", 10000, 0, None), ("HST", 2600, 0, "ITC_WAITS")]
    src, _ = read(w, "Print Works Ltd.", "226.00", "2026-06-09", "PW-1", net="200.00", tax="26.00")
    bill = press(w, src)["bill"]
    assert bill["joined"] is True and last(w, bill["entry_no"])[2] == [("Office", 10000, 0, None), ("Repairs", 10000, 0, None), ("HST", 2600, 0, "ITC"), (OWED, 0, 22600, None)]
    assert sorted(kinds(w)) == ["BILL", "PAYMENT"] and (balance(w, "Chequing"), balance(w, OWED), balance(w, "HST")) == (-22600, 0, 2600)
    p = rec(w, line(w, "PRINT SHOP 12"))
    assert (p["owner"]["what"], p["total"], [x["says"] for x in p["proofs"]]) == ("PAYMENT", "226.00", ["PRINT SHOP 12"])


def test_money_received_counts_as_a_sale_only_with_a_tax_choice(txn):
    w = firm(txn, "TXB")
    sales = lambda *p, **k: {"day": "2026-06-15", "account": money(w), **k, "parts": list(p)}
    a = enter(w, "IN", sales(part(w, "Sales and services", tax="13"), amount="113.00", what="Counter sales of the week"))
    b = enter(w, "IN", sales(part(w, "Sales and services", tax="0"), amount="50.00", what="Shipped abroad"))
    c = enter(w, "IN", sales(part(w, "Interest and investment income"), amount="20.00", what="Interest"))
    d = enter(w, "IN", sales(part(w, "Rent received", tax="AMOUNT", gst="5.00"), amount="105.00", what="Rent of the spare desk"))
    assert [last(w, x["no"])[2] for x in (a, b, c, d)] == [
        [("Chequing", 11300, 0, None), ("Sales and services", 0, 10000, None), ("HST", 0, 1300, "HST")],
        [("Chequing", 5000, 0, None), ("Sales and services", 0, 5000, None)],
        [("Chequing", 2000, 0, None), ("Interest and investment income", 0, 2000, None)],
        [("Chequing", 10500, 0, None), ("Rent received", 0, 10000, None), ("HST", 0, 500, "HST")]]
    # 101: 100.00 + 50.00 + 100.00; the interest is not a sale. 103: 13.00 + 5.00
    assert boxes(web(w, "gst_prepare", period_end="2026-06-30"), "101", "103") == (25000, 1800)
    assert did(act(w, a, "VOID", reason="It was entered twice"))["state"] == "VOID"
    assert boxes(web(w, "gst_prepare", period_end="2026-06-30"), "101", "103") == (15000, 500)


# 15.21
def test_a_journal_must_balance_on_the_page_and_in_a_call(txn):
    v = lambda *l: {"day": "2026-06-30", "what": "Correction of June", "lines": list(l)}
    x, y = {"account": acc(txn, "Office"), "debit": "100.10"}, {"account": acc(txn, "Repairs"), "credit": "100.00"}
    before = count(txn, "tfai_entry")
    f = form(txn, "JOURNAL", values=v(x, y))
    assert says(f["faults"]) == faults(say(txn, "JOURNAL", v(x, y))) == {"lines": "Debit is 0.10 higher than credit."}
    assert (f["debit"], f["credit"], f["difference"], f["higher"]) == ("100.10", "100.00", "0.10", "DEBIT")
    assert faults(say(txn, "JOURNAL", v(x, {**y, "credit": "1,100.35"}))) == {"lines": "Credit is 1,000.25 higher than debit."}
    assert count(txn, "tfai_entry") == before
    r = enter(txn, "JOURNAL", v(x, y, {"account": acc(txn, "Meals"), "credit": "0.10", "party": "Lunch room", "tag": "June"}))
    assert last(txn, r["no"]) == (1, "POSTED", [("Office", 10010, 0, None), ("Repairs", 0, 10000, None), ("Meals", 0, 10, None)])
    z = rec(txn, r["no"])
    assert (z["kind"], z["says"], z["total"], z["owner"]["what"], z["lines"][2]["party"], z["lines"][2]["tag"]) == ("JOURNAL", "Correction of June", "100.10", "BOOKING", "Lunch room", "June")


def test_a_cost_paid_by_a_person_is_owed_to_that_person(txn):
    who = "SHAREHOLDER:" + put(txn, "SHAREHOLDER", name="Pat Birch", relation="SHAREHOLDER", account=STAFF_OWNER)
    f = form(txn, "PRIVATE")
    assert {"key": who, "name": "Pat Birch"} in f["choices"]["persons"] and "money" not in f["choices"]
    v = {"day": "2026-06-18", "person": who, "amount": "22.60", "what": "Paper for the printer", "parts": [part(txn, "Office", tax="13")]}
    r = enter(txn, "PRIVATE", v)
    assert last(txn, r["no"])[2] == [(STAFF_OWNER, 0, 2260, None), ("Office", 2000, 0, None), ("HST", 260, 0, "ITC_WAITS")] and (r["person"], r["paper"]) == ("Pat Birch", "MISSING")
    # its invoice arrives: the bill is paid by the same person
    src, _ = read(txn, "Pat's Paper Shop", "22.60", "2026-06-18", "PP-3", net="20.00", tax="2.60")
    bill = press(txn, src)["bill"]
    assert bill["joined"] is True and rec(txn, r["id"])["state"] == "VOID"
    assert last(txn, bill["entry_no"])[2] == [("Office", 2000, 0, None), ("HST", 260, 0, "ITC"), (STAFF_OWNER, 0, 2260, None)]


def test_a_thing_for_years_and_a_cost_of_several_months_go_into_the_registers(txn):
    a = enter(txn, "OUT", out(txn, "2026-06-12", "1130.00", part(txn, "Computers", tax="13", **{"class": "50"}, in_service="2026-06-15", name="Laptop of the shop"), party=add(txn, "SUPPLIER", "Quarry Computers")["id"]))
    assert last(txn, a["no"])[2] == [("Chequing", 0, 113000, None), ("Computers", 100000, 0, None), ("HST", 13000, 0, "ITC_WAITS")]
    c, = register(txn, "ASSET")
    assert (c["name"], c["category"], c["cost"], c["acquired"], c["in_service"], c["tax_class"], c["account"], c["how"]) == ("Laptop of the shop", "COMPUTER", 100000, "2026-06-12", "2026-06-15", "50", "Computers", "PURCHASE")
    assert [(i["kind"], i["name"], i["class"], i["in_service"]) for i in rec(txn, a["id"])["items"]] == [("ASSET", "Laptop of the shop", "50", "2026-06-15")]
    b = enter(txn, "OUT", out(txn, "2026-06-20", "1200.00", part(txn, "Insurance", **{"from": "2026-07-01", "to": "2027-06-30"}), what="Insurance of the office"))
    d, = register(txn, "DEFERRAL")
    assert (d["type"], d["amount"], d["from"], d["to"], d["booked"], d["account"]) == ("PREPAID", 120000, "2026-07-01", "2027-06-30", "2026-06-20", "Insurance")
    # the registers follow the entries
    n = did(act(txn, a, "CHANGE", version_no=1, values={"parts": [part(txn, "Computers", tax="13", **{"class": "50"}, in_service="2026-06-20", name="Laptop of the shop")]}, reason="Used from the 20th"))
    assert n["version_no"] == 2 and [x["in_service"] for x in register(txn, "ASSET")] == ["2026-06-20"]
    for x in (a, b):
        did(act(txn, x, "VOID", reason="Taken out again"))
    assert register(txn, "ASSET") == register(txn, "DEFERRAL") == []


def test_other_currencies_need_an_amount_and_a_rate(txn):
    w = company(txn, "TXL", usd=True)
    w["inst"].bank_rates(("USD", "2026-06-10", "1.37"))
    us = money(w, "US account")
    # 100.00 USD are 137.00 CAD; 88.50 of it is the cost (121.245, rounded up) and the rest the tax
    a = enter(w, "OUT", {"day": "2026-06-10", "account": us, "amount": "100.00", "what": "Fair in Buffalo", "parts": [part(w, "Travel", tax="13")]})
    assert last(w, a["no"])[2] == [("US account", 0, 13700, None), ("Travel", 12125, 0, None), ("HST", 1575, 0, "ITC_WAITS")]
    assert (a["currency"], a["amount"], a["cad"], a["rate"], a["source"], a["parts"][0]["net"], a["parts"][0]["hst"]) == ("USD", "100.00", "137.00", "1.37", "BANK_OF_CANADA", "121.25", "15.75")
    assert rec(w, a["no"])["lines"][0]["foreign"] == "100.00"
    # moved between two currencies: the two amounts give the rate, and no exchange difference comes from it
    v = {"day": "2026-06-11", "account": money(w), "to": us, "amount": "140.00"}
    assert faults(say(w, "MOVE", v)) == {"to_amount": "Enter the amount that arrived, in USD."}
    b = enter(w, "MOVE", {**v, "to_amount": "100.00"})
    assert last(w, b["no"])[2] == [("Chequing", 0, 14000, None), ("US account", 14000, 0, None)] and (b["to_amount"], b["to_currency"]) == ("100.00", "USD")
    x = rec(w, b["no"])["lines"][1]
    assert (x["foreign"], x["currency"], D(x["rate"]), x["source"]) == ("100.00", "USD", D("1.4"), "OWN")
    # F-504: a line of a journal in another currency
    fee = {"account": acc(w, "Bank fees and interest"), "debit": "13.70"}
    j = lambda **k: {"day": "2026-06-12", "what": "Fee of the bank", "lines": [{"account": us, "credit": "13.70", **k}, fee]}
    full = {"currency": "USD", "foreign": "10.00", "rate": "1.37", "source": "BANK_OF_CANADA"}
    for given, want in (({}, {"lines_1_currency": "This account is kept in USD. Enter the amount in USD with its rate."}), ({**full, "foreign": ""}, {"lines_1_foreign": "Enter the amount in USD."}),
                        ({**full, "rate": ""}, {"lines_1_rate": "Enter the rate and where it comes from."}), ({**full, "source": ""}, {"lines_1_source": "Enter the rate and where it comes from."}),
                        ({**full, "rate": "1.40"}, {"lines_1_credit": "At this rate it is 14.00 in Canadian dollars."})):
        assert says(form(w, "JOURNAL", values=j(**given))["faults"]) == faults(say(w, "JOURNAL", j(**given))) == want, given
    assert last(w, enter(w, "JOURNAL", j(**full))["no"])[2] == [("US account", 0, 1370, None), ("Bank fees and interest", 1370, 0, None)]


def test_a_transfer_between_two_foreign_accounts_has_the_same_value_from_either_bank_line(txn):
    """The rate of what left the first account gives the value; the rate of the other side comes out of it. Each currency keeps a rate of its own."""
    w = company(txn, "TXE", usd=True, eur=True)
    w["inst"].bank_rates(("USD", "2026-06-15", "1.35"), ("USD", "2026-06-16", "1.35"), ("EUR", "2026-06-16", "1.5"))
    eu = money(w, "EU account")
    confirm(w, csv_import(w["bk"], w["usd"], "2026-06-01", "2026-06-30", [("2026-06-15", "CAME EARLY", "110.00"), ("2026-06-16", "CAME LATE", "110.00")], "0.00", "220.00")[1])
    sides = lambda no: [(x["foreign"], x["currency"], D(x["rate"]), x["source"]) for x in rec(w, no)["lines"]]
    # 100.00 EUR at 1.50 are 150.00 CAD; 150.00 / 110.00 USD = 1.36363636
    late = enter(w, "MOVE", {"account": eu, "amount": "100.00"}, line=line(w, "CAME LATE"))
    assert last(w, late["no"])[2] == [("EU account", 0, 15000, None), ("US account", 15000, 0, None)]
    assert sides(late["no"]) == [("100.00", "EUR", D("1.5"), "BANK_OF_CANADA"), ("110.00", "USD", D("1.36363636"), "STATEMENT")]
    # the day before there was no rate for the euro: 110.00 USD at 1.35 are 148.50 CAD, so a euro is 1.485
    early = enter(w, "MOVE", {"account": eu, "amount": "100.00"}, line=line(w, "CAME EARLY"))
    assert last(w, early["no"])[2] == [("EU account", 0, 14850, None), ("US account", 14850, 0, None)]
    assert sides(early["no"]) == [("100.00", "EUR", D("1.485"), "STATEMENT"), ("110.00", "USD", D("1.35"), "STATEMENT")]


def test_every_field_names_its_own_fault_on_the_page_and_in_the_call(txn):
    w, before = txn, count(txn, "tfai_entry")
    good = out(w, "2026-06-10", "10.00", part(w, "Office"))
    p = lambda name="Office", **k: {**good, "parts": [part(w, name, **k)]}
    two = lambda *amounts: {**good, "parts": [part(w, "Office", x) for x in amounts]}
    income = {**good, "parts": [part(w, "Sales and services")]}
    j = lambda *l: {"day": "2026-06-10", "what": "Journal", "lines": list(l)}
    office, repairs = acc(w, "Office"), acc(w, "Repairs")
    number = "Enter an amount from 0.00 to 999,999,999.99."
    kept = "This account is kept by the invoices and bills. Record a payment instead."
    table = [
        ("OUT", {**good, "day": ""}, {"day": "Enter the day."}),
        ("OUT", {**good, "day": "2026-13-01"}, {"day": "Enter a day in the form 2026-07-15."}),
        ("OUT", {**good, "day": "2026-07-11"}, {"day": "This day is too far ahead. Choose a day up to 2026-07-10."}),
        ("OUT", {**good, "day": "2025-12-31"}, {"day": "The books of 2025 are not kept here. Choose a day from 2026-01-01."}),
        ("OUT", {**good, "account": ""}, {"account": "Choose the account of the money."}),
        ("OUT", {**good, "account": office}, {"account": "Choose the account of the money."}),
        ("OUT", {**good, "amount": ""}, {"amount": "Enter an amount above 0.00."}),
        ("OUT", {**good, "amount": "0"}, {"amount": "Enter an amount above 0.00."}),
        ("OUT", {**good, "amount": "ten"}, {"amount": number}),
        ("OUT", {**good, "amount": "1.234"}, {"amount": "An amount in CAD has at most 2 decimals."}),
        ("OUT", {**good, "what": "x" * 201}, {"what": "At most 200 characters; 201 were typed."}),
        ("OUT", {**good, "note": "SIN 046 454 286"}, {"note": "A social insurance number does not belong here."}),
        ("OUT", {**good, "party": str(uuid.uuid4())}, {"party": "Choose a supplier or customer of the list."}),
        ("OUT", {**good, "files": [str(uuid.uuid4())]}, {"files": "Choose a file of the list."}),
        ("OUT", {**good, "files": "one"}, {"files": "A list is expected."}),
        ("OUT", {**good, "parts": []}, {"parts": "Add at least one part."}),
        ("OUT", two(*["0.10"] * 51), {"parts": "At most 50 parts."}),
        ("OUT", {**good, "parts": [{"amount": "10.00"}]}, {"parts_1_account": "Choose an account."}),
        ("OUT", p(OWED), {"parts_1_account": kept}),
        ("OUT", p("Customers owe us"), {"parts_1_account": kept}),
        ("OUT", p(WAIT), {"parts_1_account": "Choose the account that the money is for."}),
        ("OUT", p("Corporate card"), {"parts_1_account": 'Use "Moved between accounts" for money between own accounts.'}),
        ("OUT", p("Retained earnings"), {"parts_1_account": "Choose another account. The retained earnings follow from the years before."}),
        ("OUT", two(None, None), {"parts_2_amount": "Enter the amount. Only one part can take the rest."}),
        ("OUT", two("4.00", "abc"), {"parts_2_amount": "Enter an amount, for example 120.00."}),
        ("OUT", two("10.00", "0"), {"parts_2_amount": "A part cannot be 0.00."}),
        ("OUT", two("10.00", None), {"parts_2_amount": "Nothing is left for this part."}),
        ("OUT", two("12.50", None), {"parts_2_amount": "The other parts are 2.50 above the amount."}),
        ("OUT", two("4.00", "5.00"), {"parts": "The parts add up to 9.00, the amount is 10.00."}),
        ("OUT", p(tax="7"), {"parts_1_tax": "Choose an entry of the list."}),
        ("OUT", p(tax="0"), {"parts_1_tax": "Choose an entry of the list."}),
        ("OUT", p(tax="AMOUNT"), {"parts_1_gst": "Enter the amount of the GST/HST."}),
        ("OUT", p(tax="AMOUNT", gst="10.00"), {"parts_1_gst": "The GST/HST is part of the amount and must be lower."}),
        ("OUT", p("Sales and services", tax="13"), {"parts_1_tax": "GST/HST on money paid belongs to a cost. For a refund to a customer issue a credit note."}),
        ("OUT", {**p(tax="13"), "no_paper": "YES"}, {"parts_1_tax": 'Without an invoice the GST/HST is part of the cost. Choose "No GST/HST".'}),
        ("OUT", {**good, "no_paper": "PERHAPS"}, {"no_paper": "Choose yes or no."}),
        ("OUT", p(tag="t" * 61), {"parts_1_tag": "At most 60 characters; 61 were typed."}),
        ("OUT", p("Insurance", **{"from": "2026-07-01"}), {"parts_1_to": "Enter the first and the last day."}),
        ("OUT", p("Insurance", to="2026-07-01"), {"parts_1_from": "Enter the first and the last day."}),
        ("OUT", p("Insurance", **{"from": "2026-07-02", "to": "2026-07-01"}), {"parts_1_to": "The last day is before the first day."}),
        ("OUT", p("Insurance", **{"from": "2026-07-01", "to": "2036-07-10"}), {"parts_1_to": "At most ten years."}),
        ("OUT", p("Investments", **{"from": "2026-07-01", "to": "2026-08-01"}), {"parts_1_from": "Only a cost can be spread over months."}),
        ("OUT", p("Computers"), {"parts_1_in_service": "Enter the first day of use.", "parts_1_class": "Enter the class, for example 50 for computers."}),
        ("OUT", p("Computers", in_service="2026-06-10", **{"class": "fifty"}), {"parts_1_class": "Enter the class as a number, for example 50 or 14.1."}),
        ("IN", {**good, "amount": "0.00"}, {"amount": "Enter an amount above 0.00."}),
        ("IN", p(tax="13"), {"parts_1_tax": "GST/HST on money received belongs to a sale. For a refund from a supplier record the credit note."}),
        ("MOVE", {"day": "2026-06-10", "account": money(w), "to": money(w), "amount": "10.00"}, {"to": "Choose two different accounts."}),
        ("MOVE", {"day": "2026-06-10", "account": money(w), "to": "", "amount": "10.00"}, {"to": "Choose the account of the money."}),
        ("PRIVATE", {k: v for k, v in good.items() if k != "account"}, {"person": "Choose who paid."}),
        ("PRIVATE", {**{k: v for k, v in good.items() if k != "account"}, "person": "EMPLOYEE:nobody"}, {"person": "Choose the person who paid."}),
        ("JOURNAL", {**j({"account": office, "debit": "1.00"}, {"account": repairs, "credit": "1.00"}), "what": ""}, {"what": "Enter what the entry is for."}),
        ("JOURNAL", j({"account": office, "debit": "1.00"}), {"lines": "Enter at least two lines."}),
        ("JOURNAL", j(*[{"account": office, "debit": "1.00"}] * 201), {"lines": "At most 200 lines."}),
        ("JOURNAL", j({"account": office, "debit": "1.00", "credit": "1.00"}, {"account": repairs, "credit": "1.00"}), {"lines_1_credit": "Enter a debit or a credit, not both."}),
        ("JOURNAL", j({"account": office}, {"account": repairs, "credit": "1.00"}), {"lines_1_debit": "Enter a debit or a credit."}),
        ("JOURNAL", j({"account": office, "debit": "one"}, {"account": repairs, "credit": "1.00"}), {"lines_1_debit": "Enter an amount, for example 120.00."}),
        ("JOURNAL", j({"account": "", "debit": "1.00"}, {"account": OWED, "credit": "1.00"}), {"lines_1_account": "Choose an account.", "lines_2_account": "Choose an account."}),
        ("JOURNAL", j({"account": acc(w, OWED), "debit": "1.00"}, {"account": repairs, "credit": "1.00"}), {"lines_1_account": kept}),
        ("JOURNAL", j({"account": money(w), "debit": "1.00", "currency": "USD", "foreign": "1.00", "rate": "1.00", "source": "OWN"}, {"account": repairs, "credit": "1.00"}), {"lines_1_currency": "This account is kept in Canadian dollars."}),
        ("JOURNAL", j({"account": office, "debit": "1.00", "foreign": "0.70"}, {"account": repairs, "credit": "1.00"}), {"lines_1_currency": "Choose the currency of this amount."}),
        ("JOURNAL", j({"account": office, "debit": "1.00", "currency": "XYZ"}, {"account": repairs, "credit": "1.00"}), {"lines_1_currency": "Choose a currency of the list."}),
    ]
    for kind, values, want in table:
        f = form(w, kind, values=values)
        assert says(f["faults"]) == want, (kind, want, f["faults"])
        assert faults(say(w, kind, values)) == want, (kind, want)
    with registration(w, **{"F-036": False}):  # a company that is not registered: no tax on its sales, and the tax of a cost is part of the cost
        assert faults(say(w, "IN", {**income, "parts": [{**income["parts"][0], "tax": "13"}]})) == {"parts_1_tax": "The company is not registered for GST/HST on this day."}
        r = enter(w, "OUT", {**p(tax="13"), "amount": "11.30"})
        assert last(w, r["no"])[2] == [("Chequing", 0, 1130, None), ("Office", 1130, 0, None)] and ("hst" in r, r["cost_hst"]) == (False, "1.30")
    # a field, a kind or a step that does not exist
    x = say(w, "OUT", {**good, "colour": "red"})
    assert (no(x), "amount" in x["allowed"], no(say(w, "OUT", p(colour="red"))), no(say(w, "GIFT", good)), no(say(w, "OUT", good, new_id="one"))) == (("E-INPUT", "colour"), True, ("E-INPUT", "parts.colour"), ("E-INPUT", "kind"), ("E-INPUT", "new_id"))
    assert (no(call(w, "entry_do", action="FORGET")), no(call(w, "entry_list", view="TABLE")), no(act(w, {"id": str(uuid.uuid4())}, "VOID", reason="Not there"))) == (("E-INPUT", "action"), ("E-INPUT", "view"), ("E-NOT-FOUND", "id"))
    assert count(w, "tfai_entry") == before + 1


# 15.34
def test_the_same_request_makes_one_entry(txn):
    v, new = out(txn, "2026-06-10", "15.00", part(txn, "Office"), what="Sent three times"), str(uuid.uuid4())
    before = count(txn, "tfai_entry")
    with ThreadPoolExecutor(3) as pool:
        r = list(pool.map(lambda _: say(txn, "OUT", v, new_id=new), range(3)))
    assert sorted(x["outcome"] for x in r) == ["RECORDED", "UNCHANGED", "UNCHANGED"] and len({x["record"]["no"] for x in r}) == 1 and {x["record"]["id"] for x in r} == {new}
    again = say(txn, "OUT", v, new_id=new)
    assert (again["outcome"], again["record"]["number"], count(txn, "tfai_entry")) == ("UNCHANGED", r[0]["record"]["number"], before + 1)


# 15.25
def test_an_entry_by_hand_is_changed_and_taken_out_with_a_reason_and_stays_readable(txn):
    a = enter(txn, "OUT", out(txn, "2026-06-10", "15.00", part(txn, "Office", tag="Counter"), what="Wrong account"))
    v = {"parts": [part(txn, "Repairs", tag="Counter")]}
    assert faults(act(txn, a, "CHANGE", version_no=1, values=v)) == {"reason": WHY} and no(act(txn, a, "CHANGE", values=v, reason="No version"))[0] == "E-INPUT"
    n = did(act(txn, a, "CHANGE", version_no=1, values=v, reason="It was a repair"))
    assert (n["version_no"], n["no"], last(txn, a["no"])) == (2, a["no"], (2, "POSTED", [("Chequing", 0, 1500, None), ("Repairs", 1500, 0, None)]))
    x = act(txn, a, "CHANGE", version_no=1, values=v, reason="From an old page")
    assert (x["code"], x["version_no"], act(txn, a, "CHANGE", version_no=2, values=v, reason="The same again")["outcome"]) == ("E-STATE-TRANSITION", 2, "UNCHANGED")
    # only the amount changes: the one part follows
    assert last(txn, did(act(txn, a, "CHANGE", version_no=2, values={"amount": "16.00"}, reason="One dollar more"))["no"])[2] == [("Chequing", 0, 1600, None), ("Repairs", 1600, 0, None)]
    assert faults(act(txn, a, "VOID")) == {"reason": WHY}
    n = did(act(txn, a, "VOID", reason="It was never bought"))
    assert (n["state"], n["version_no"], last(txn, a["no"])[:2]) == ("VOID", 4, (4, "VOID"))
    r = rec(txn, a["no"])
    assert (r["state"], r["reason"], r["says"], r["total"]) == ("VOID", "It was never bought", "Wrong account", "16.00")
    assert [(h["version_no"], h["state"], h.get("reason")) for h in r["history"]] == [(4, "VOID", "It was never bought"), (3, "POSTED", "One dollar more"), (2, "POSTED", "It was a repair"), (1, "POSTED", None)]
    assert all(h["by"] and h["at"] for h in r["history"]) and [x["account"] for x in r["history"][3]["lines"]] == ["Chequing", "Office"]
    assert act(txn, a, "VOID", reason="Once more")["outcome"] == "UNCHANGED"
    x = act(txn, a, "CHANGE", version_no=4, values=v, reason="Too late")
    assert (x["code"], x["number"], x["state"], call(txn, "entry_list", view="FORM", id=a["id"])["code"]) == ("E-BOOKING-STATE", a["number"], "VOID", "E-BOOKING-STATE")
    shown = lambda **p: a["no"] in [y["no"] for y in lst(txn, q="wrong account", **p)["rows"]]
    assert (shown(), shown(state="VOID"), shown(state="ALL")) == (False, True, True)


# 15.32
def test_an_entry_holds_twenty_files_and_a_copy_holds_none(txn):
    files = [txn["inst"].register(txn["bk"].usr, txn["bk"].cid, f"Synthetic receipt {i}".encode(), f"receipt-{i:02d}.txt") for i in range(21)]
    v = out(txn, "2026-06-03", "21.00", part(txn, "Travel", tag="Fair"), what="Day at the fair", note="Bus and entry")
    a = enter(txn, "OUT", {**v, "files": files[:20]})
    assert ([x["source_id"] for x in a["files"]], a["files"][0]["name"], a["paper"], f"BOOKING:{a['id']}" in missing(txn)) == (files[:20], "receipt-00.txt", "ADDED", False)
    assert faults(act(txn, a, "CHANGE", version_no=1, values={"files": files}, reason="One more")) == {"files": "At most 20 files."}
    f = form(txn, copy=a["id"])
    assert (f["copy"], f["kind"], f["values"]["day"], f["values"]["what"], f["values"]["note"], "files" in f["values"], "id" in f) == (a["number"], "OUT", "2026-07-10", "Day at the fair", "Bus and entry", False, False)
    assert [(x["account_name"], x["amount"], x["tag"]) for x in f["items"]] == [("Travel", "21.00", "Fair")]
    b = enter(txn, "OUT", {"day": f["values"]["day"], "account": f["values"]["account"], "amount": f["values"]["amount"], "what": f["values"]["what"], "parts": [{"account": f["items"][0]["account"], "tag": "Fair"}]})
    assert (b["id"] != a["id"], b["paper"], "files" in b) == (True, "MISSING", False)
    # the program says when there never was an invoice; then nobody asks for it
    n = did(act(txn, a, "CHANGE", version_no=1, values={"files": [], "no_paper": "YES"}, reason="There is only the statement"))
    assert (n["paper"], n["no_paper"], f"BOOKING:{a['id']}" in missing(txn)) == ("NONE", "YES", False)
    assert "no_paper" not in form(txn, copy=a["id"])["values"]


# ---------------------------------------------------------------- 2. what a bank line was for; split and merge (R-264)
# 15.22
def test_a_bank_line_is_split_and_the_last_part_takes_the_rest(txn):
    w = firm(txn, "TXD")
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-03", "WAREHOUSE CLUB", "-100.00"), ("2026-06-04", "REFUND DESK", "40.00")], "500.00"))
    l = line(w, "WAREHOUSE CLUB")
    r = rec(w, l)
    assert (r["state"], r["kind"], r["says"], r["line"], r["proofs"][0]["amount"], last(w, r["no"])[2]) == ("CLARIFY", "CLARIFY", "WAREHOUSE CLUB", l, "100.00", [("Chequing", 0, 10000, None), (WAIT, 10000, 0, None)])
    f = form(w, line=l)
    assert (f["kind"], set(f["fixed"]) >= {"day", "account", "amount"}, f["values"]["day"], f["values"]["amount"], f["line"]["says"], form(w, line=line(w, "REFUND DESK"))["kind"]) == ("OUT", True, "2026-06-03", "100.00", "WAREHOUSE CLUB", "IN")
    x = {"parts": [part(w, "Office", "45.00"), part(w, "Meals", "45.00")]}
    assert says(form(w, line=l, values=x)["faults"]) == faults(say(w, "OUT", x, line=l)) == {"parts": "The parts add up to 90.00, the line is 100.00."}
    # 33.33 with 13 percent: 3.83 and 29.50; 33.33 without; the rest 33.34 with 5 percent: 1.59 and 31.75
    v = {"parts": [part(w, "Office", "33.33", tax="13", tag="Shop"), part(w, "Meals", "33.33"), part(w, "Repairs", tax="5", note="Lock of the door")]}
    f = form(w, line=l, values=v)
    assert (f["faults"], [(i["net"], i.get("hst")) for i in f["items"]], f["items"][2]["gross"]) == ([], [("29.50", "3.83"), ("33.33", None), ("31.75", "1.59")], "33.34")
    b = enter(w, "OUT", v, line=l)
    assert last(w, b["no"]) == (2, "POSTED", [("Chequing", 0, 10000, None), ("Office", 2950, 0, None), ("Meals", 3333, 0, None), ("Repairs", 3175, 0, None), ("HST", 542, 0, "ITC_WAITS")])
    assert (b["no"], b["proved"], [p["amount"] for p in b["parts"]], b["parts"][2]["note"]) == (r["no"], True, ["33.33", "33.33", "33.34"], "Lock of the door")
    n = rec(w, l)
    assert (n["no"], n["reason"], [h["kind"] for h in n["history"]], [p["line"] for p in n["proofs"]]) == (r["no"], KNOWN, ["COST", "CLARIFY"], [l])
    # what the statement shows stays: day, account and amount cannot be changed, and the line cannot be taken out
    for given in ({"amount": "99.00"}, {"account": money(w, "Corporate card")}, {"day": "2026-06-20"}):
        assert act(w, b, "CHANGE", version_no=1, values=given, reason="Try it")["outcome"] == "UNCHANGED", given
    assert last(w, b["no"])[2][0] == ("Chequing", 0, 10000, None)
    x = act(w, b, "VOID", reason="Take it out")
    assert (x["code"], x["number"], x["line"]) == ("E-BOOKING-PROVED", b["number"], l)
    # a second purpose for the same line is refused; the whole step back brings the waiting line back under its number
    assert no(say(w, "OUT", {"parts": [part(w, "Office")]}, line=l)) == ("E-SETTLE-LINE", "USED")
    assert no(say(w, "PRIVATE", {"parts": [part(w, "Office")]}, line=line(w, "REFUND DESK"))) == ("E-INPUT", "line")
    assert no(say(w, "OUT", {"parts": [part(w, "Office")]}, line=line(w, "REFUND DESK"))) == ("E-SETTLE-LINE", "OTHER_SIDE")
    n = did(act(w, b, "BACK"))
    assert (n["state"], n["reason"], rec(w, l)["state"], rec(w, l)["no"], kinds(w)) == ("VOID", "The step was undone.", "CLARIFY", r["no"], ["CLARIFY", "CLARIFY"])
    assert act(w, b, "BACK")["outcome"] == "UNCHANGED" and balance(w, WAIT) == 6000


# 15.20
def test_a_transfer_between_two_own_accounts_is_one_entry_with_two_proofs(txn):
    w = firm(txn, "TXC")
    card = money(w, "Corporate card")
    slip = lambda month, last_day, lines, opening, closing: csv_import(w["bk"], w["card"], f"2026-{month}-01", f"2026-{month}-{last_day}", lines, opening, closing)[1]
    a = enter(w, "MOVE", {"day": "2026-05-10", "account": money(w), "to": card, "amount": "500.00"})
    want = [("Chequing", 0, 50000, None), ("Corporate card", 50000, 0, None)]
    assert last(w, a["no"])[2] == want and (a["paper"], a["to"]["name"]) == ("NOT_NEEDED", "Corporate card")
    may = bank(w, "2026-05-01", "2026-05-31", [("2026-05-02", "T OLD", "-150.00"), ("2026-05-11", "TO CARD", "-500.00")], "5000.00")
    o = offers(w, may)["TO CARD"]
    assert (o["kind"], o["code"], o["id"], o["day"]) == ("BOOKING", f"T{a['no']}", a["id"], "2026-05-10") and "T OLD" not in offers(w, may)
    confirm(w, may, "TO CARD")
    owed = slip("05", "31", [("2026-05-12", "PAYMENT THANK YOU", "500.00")], "1150.00", "650.00")
    assert offers(w, owed)["PAYMENT THANK YOU"]["code"] == f"T{a['no']}"
    confirm(w, owed, "PAYMENT THANK YOU")
    r = rec(w, a["id"])
    assert ([(p["says"], p["incoming"], p["account"]) for p in r["proofs"]], last(w, a["no"])[2], kinds(w)) == ([("TO CARD", False, "Chequing"), ("PAYMENT THANK YOU", True, "Corporate card")], want, ["TRANSFER", "CLARIFY"])
    # nobody entered it before: the second half is offered the first
    june = bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD PAYMENT JUNE", "-300.00")], "4350.00")
    confirm(w, june)
    n = rec(w, line(w, "CARD PAYMENT JUNE"))["no"]
    owed = slip("06", "30", [("2026-06-06", "PAYMENT JUNE", "300.00")], "650.00", "350.00")
    o = offers(w, owed)["PAYMENT JUNE"]
    assert (o["kind"], o["code"], o["id"], o["customer"], o["day"]) == ("TRANSFER", f"T{n}", line(w, "CARD PAYMENT JUNE"), "Chequing", "2026-06-05")
    confirm(w, owed, "PAYMENT JUNE")
    r = rec(w, line(w, "PAYMENT JUNE"))
    assert (r["no"], r["kind"], r["day"], r["booking"]["origin"], len(r["proofs"]), last(w, n)[2]) == (n, "TRANSFER", "2026-06-05", "BANK", 2, [("Chequing", 0, 30000, None), ("Corporate card", 30000, 0, None)])
    # a person joins two lines that lie further apart
    confirm(w, bank(w, "2026-07-01", "2026-07-09", [("2026-07-01", "T OUT A", "-200.00"), ("2026-07-02", "T OUT B", "-200.00"), ("2026-07-03", "T IN C", "200.00")], "4050.00"))
    confirm(w, slip("07", "09", [("2026-07-08", "C IN A", "200.00"), ("2026-07-08", "C IN SMALL", "150.00")], "350.00", "0.00"))
    wait = rec(w, line(w, "T OUT A"))
    assert [(x["what"], x["says"], x["incoming"], x["account"], x["day"]) for x in wait["near"]] == [("HALF", "C IN A", True, "Corporate card", "2026-07-08")]
    for one, other, why in (("T OUT A", "T OUT B", "OTHER_SIDE"), ("T OUT A", "T IN C", "SAME_ACCOUNT"), ("T OUT A", "C IN SMALL", "AMOUNT"), ("T OLD", "C IN SMALL", "DAYS")):
        assert no(both(w, "TRANSFER", one, other)) == ("E-SETTLE-LINE", why), (one, other)
    half = rec(w, line(w, "C IN A"))["no"]
    b = did(both(w, "TRANSFER", "C IN A", "T OUT A"))  # the order of the two does not matter
    assert (b["no"], b["kind"], b["day"], b["origin"], last(w, half)[1]) == (wait["no"], "MOVE", "2026-07-01", "BANK", "VOID")
    assert both(w, "TRANSFER", "T OUT A", "C IN A")["outcome"] == "UNCHANGED" and no(both(w, "TRANSFER", "T OUT B", "C IN A")) == ("E-SETTLE-LINE", "USED")
    # and takes them apart again: both wait under their own numbers
    did(act(w, b, "BACK"))
    assert [(rec(w, line(w, x))["no"], rec(w, line(w, x))["state"]) for x in ("T OUT A", "C IN A")] == [(wait["no"], "CLARIFY"), (half, "CLARIFY")]


# 15.23
def test_an_entry_by_hand_and_its_bank_line_become_one_and_can_be_parted(txn):
    w = firm(txn, "TXE")
    a = enter(w, "OUT", out(w, "2026-06-10", "40.00", part(w, "Office"), what="Corner shop"))
    b = enter(w, "OUT", out(w, "2026-06-10", "25.00", part(w, "Meals"), what="Kiosk"))
    st = bank(w, "2026-06-01", "2026-06-30", [("2026-06-11", "KIOSK ONE", "-25.00"), ("2026-06-12", "CORNER SHOP", "-40.00"), ("2026-06-12", "KIOSK TWO", "-25.00"), ("2026-06-13", "KIOSK THREE", "-12.00")], "500.00")
    o = offers(w, st)
    # one line for one entry has a code; two lines for one entry have none: a person decides
    assert (o["CORNER SHOP"]["code"], o["CORNER SHOP"]["number"], (o.get("KIOSK ONE") or {}).get("code"), (o.get("KIOSK TWO") or {}).get("code"), "KIOSK THREE" in o) == (f"T{a['no']}", "Corner shop", None, None, False)
    confirm(w, st, "CORNER SHOP")
    r = rec(w, a["id"])
    # the two lines with an open question wait for the answer; only the third one stands as "To be clarified"
    assert (kinds(w), [p["says"] for p in r["proofs"]], r["day"], r["booking"]["reason"], last(w, a["no"])[0]) == (["COST", "COST", "CLARIFY"], ["CORNER SHOP"], "2026-06-10", "Found on the bank statement.", 1)
    n = did(act(w, a, "BACK"))
    l = line(w, "CORNER SHOP")
    waits = rec(w, l)
    assert (n["state"], n.get("proved"), waits["state"], len(kinds(w)), balance(w, "Chequing")) == ("POSTED", None, "CLARIFY", 4, -4000 - 2500 - 1200 - 4000)
    assert [(f["line"], f["amount"]) for f in rec(w, a["id"])["fits"]] == [(l, "40.00")] and [(x["kind"], x["id"]) for x in waits["offers"]] == [("BOOKING", a["id"])]
    n = did(act(w, a, "PROVE", line=l))
    assert (n["proved"], last(w, waits["no"])[1], len(kinds(w)), act(w, a, "PROVE", line=l)["outcome"]) == (True, "VOID", 3, "UNCHANGED")
    assert w["inst"].sql("SELECT reason FROM tfai_entry WHERE company_id = %s AND entry_no = %s ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, waits["no"]])[0][0] == f"The bank line is transaction {a['number']}."
    # parted once more, the line waits under the number it had
    did(act(w, a, "BACK"))
    assert rec(w, l)["no"] == waits["no"]
    did(act(w, a, "PROVE", line=l))
    assert no(act(w, b, "PROVE", line=line(w, "KIOSK THREE"))) == ("E-SETTLE-LINE", "OTHER_LINE") and no(act(w, b, "BACK")) == ("E-SETTLE-LINE", "GONE")
    # two different payments of the same amount: the program asks, a person says so
    x = say(w, "OUT", {"parts": [part(w, "Meals")]}, line=line(w, "KIOSK ONE"))
    assert (no(x), [(i["id"], i["kind"]) for i in x["items"]]) == (("E-SETTLE-LINE", "RECORDED"), [(b["id"], "BOOKING")])
    use(w, "KIOSK ONE", part(w, "Meals"), separate="YES")
    did(act(w, b, "PROVE", line=line(w, "KIOSK TWO")))
    x = say(w, "OUT", out(w, "2026-06-14", "12.00", part(w, "Meals")))
    assert (no(x), [(i["line"], i["amount"]) for i in x["items"]]) == (("E-SETTLE-LINE", "FITS"), [(line(w, "KIOSK THREE"), "12.00")])
    enter(w, "OUT", out(w, "2026-06-14", "12.00", part(w, "Meals")), separate="YES")
    assert (balance(w, "Office"), balance(w, "Meals"), balance(w, WAIT)) == (4000, 2500 + 2500 + 1200, 1200)


def test_a_line_that_stands_on_two_statements_counts_once(txn):
    w = firm(txn, "TXF")
    confirm(w, bank(w, "2026-03-01", "2026-03-31", [("2026-03-15", "FEE ONE", "-5.00"), ("2026-03-16", "FEE TWO", "-5.00"), ("2026-03-30", "INTERNET MARCH", "-60.00")], "500.00"))
    confirm(w, compared(w, bank(w, "2026-03-28", "2026-04-30", [("2026-03-30", "INTERNET AGAIN", "-60.00"), ("2026-04-10", "FEE APRIL", "-5.00")], "490.00")))
    assert balance(w, WAIT) == 13500 and [(x["what"], x["says"]) for x in rec(w, line(w, "INTERNET MARCH"))["near"]] == [("DOUBLE", "INTERNET AGAIN")]
    for one, other, why in (("FEE ONE", "INTERNET AGAIN", "OTHER_LINE"), ("FEE ONE", "FEE APRIL", "DAYS"), ("FEE ONE", "FEE TWO", "STATEMENT")):
        assert no(both(w, "DOUBLE", one, other)) == ("E-SETTLE-LINE", why), (one, other)
    r = both(w, "DOUBLE", "INTERNET MARCH", "INTERNET AGAIN")
    assert (r["outcome"], "record" in r, both(w, "DOUBLE", "INTERNET MARCH", "INTERNET AGAIN")["outcome"], balance(w, WAIT), len(kinds(w))) == ("RECORDED", False, "UNCHANGED", 7500, 4)
    d = rec(w, line(w, "INTERNET MARCH"))
    assert ([(x["says"], x.get("again")) for x in d["doubles"]], d.get("near") or []) == ([("INTERNET AGAIN", True)], [])
    again = line(w, "INTERNET AGAIN")
    assert (call(w, "entry_do", action="BACK", line=again)["outcome"], call(w, "entry_do", action="BACK", line=again)["outcome"], balance(w, WAIT)) == ("RECORDED", "UNCHANGED", 13500)
    use(w, "INTERNET AGAIN", part(w, "Computer costs"))
    assert no(both(w, "DOUBLE", "INTERNET MARCH", "INTERNET AGAIN")) == ("E-SETTLE-LINE", "USED")


def test_a_line_marked_without_an_invoice_and_its_entry_say_the_same(txn):
    w = firm(txn, "TXN")
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "HARDWARE 44", "-56.50"), ("2026-06-06", "PARKING 9", "-9.00")], "300.00"))
    a = use(w, "HARDWARE 44", part(w, "Repairs", tax="13"))
    assert (last(w, a["no"])[2][1:], a["paper"]) == ([("Repairs", 5000, 0, None), ("HST", 650, 0, "ITC_WAITS")], "MISSING")
    # the entry says that there is no invoice: the tax becomes part of the cost, and the press finds nothing to match
    n = did(act(w, a, "CHANGE", version_no=1, values={"no_paper": "YES", "parts": [part(w, "Repairs")]}, reason="The receipt was never given"))
    assert (last(w, a["no"])[2], n["paper"]) == ([("Chequing", 0, 5650, None), ("Repairs", 5650, 0, None)], "NONE")
    assert [(x["text"], x["amount"], x["account"]) for x in press_list(w, 2026, view="NO_INVOICE")["rows"]] == [("HARDWARE 44", "56.50", "Repairs")]
    # the other way round: the mark ends on the page of the press, and the entry waits for its invoice again
    x, = press_list(w, 2026, view="NO_INVOICE")["rows"]
    assert missing(w) == set() and pressed(w, {"key": x["key"], "undo": True, "reason": "The receipt is expected"}, year=2026)["counts"]["undone"] == 1
    n = rec(w, a["id"])
    assert (n["booking"].get("no_paper"), n["paper"], n["reason"], missing(w), press_list(w, 2026, view="NO_INVOICE")["rows"]) == (None, "MISSING", "The receipt is expected", {f"BOOKING:{a['id']}"}, [])



def test_the_invoice_check_asks_for_no_invoice_where_the_entry_has_its_paper_or_needs_none(txn):
    """The check compares by day and words; the name of the supplier and the note of a part stand in them. Two entries with the same words are told apart by the amount."""
    w = firm(txn, "TXR")
    s = add(w, "SUPPLIER", "Harbour Parking")["id"]
    policy = w["inst"].register(w["bk"].usr, w["bk"].cid, b"Synthetic policy", "policy.txt")
    paid = lambda day, amount, *parts, **more: enter(w, "OUT", out(w, day, amount, *parts, **more))["paper"]
    assert paid("2026-06-02", "40.00", part(w, "Insurance"), party=s, what="Cover of the van", files=[policy]) == "ADDED"
    assert paid("2026-06-03", "9.00", part(w, "Travel"), party=s, what="Parking at the fair", no_paper="YES") == "NONE"
    assert paid("2026-06-04", "30.00", part(w, "Office", "10.00", note="Stamps"), part(w, "Repairs", "20.00", note="New key"), what="Shop at the corner", no_paper="YES") == "NONE"
    assert (paid("2026-06-05", "7.00", part(w, "Travel"), what="Toll", no_paper="YES"), paid("2026-06-05", "8.00", part(w, "Travel"), what="Toll")) == ("NONE", "MISSING")
    assert paid("2026-06-06", "11.00", part(w, "Travel"), party=s, what="Bus to the fair") == "MISSING"
    r = web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")["sides"][0]
    assert [(x["code"], x["party"], x["amount"]) for x in r["problems"]] == [("LEDGER_ONLY", "Toll", 800), ("LEDGER_ONLY", "Harbour Parking - Bus to the fair", 1100)]


# 15.24
def test_many_lines_get_their_purpose_at_once_and_the_closed_ones_are_named(txn):
    w = firm(txn, "TXG")
    own_year(w, "2025-12-31")
    confirm(w, bank(w, "2025-12-01", "2025-12-31", [("2025-12-10", "OLD ONE", "-11.30"), ("2025-12-11", "OLD TWO", "-11.30")], "1000.00"))
    shops = [f"SHOP {i:02d}" for i in range(58)]
    confirm(w, bank(w, "2026-01-01", "2026-01-31", [(f"2026-01-{1 + i % 28:02d}", s, "-11.30") for i, s in enumerate(shops)], "977.40"))
    lock(w, "2025-01-01", "2025-12-31")
    many = lambda rows, values=None, **p: call(w, "entry_do", action="MANY", rows=rows, **({"values": values} if values else {}), **p)
    rows = [{"line": line(w, s)} for s in ["OLD ONE", "OLD TWO", *shops]]
    before = count(w, "tfai_entry")
    r = many(rows, {"account": acc(w, "Office"), "tax": "13"}, reason="All of the office shop")
    assert (r["outcome"], r["done"], r["same"], sorted((x["says"], x["day"], x["code"], x["detail"]["period_end"]) for x in r["left"])) == ("RECORDED", 58, 0, [("OLD ONE", "2025-12-10", "E-YEAR-LOCKED", "2025-12-31"), ("OLD TWO", "2025-12-11", "E-YEAR-LOCKED", "2025-12-31")])
    # 58 times 11.30 with 13 percent: 10.00 and 1.30 each; the two of 2025 still wait
    assert (balance(w, "Office"), balance(w, "HST"), balance(w, WAIT), count(w, "tfai_entry") - before) == (58000, 7540, 2260, 58)
    # what is booked already is changed with a reason, and what has it already stays as it is
    ids = [{"id": rec(w, line(w, s))["booking"]["id"]} for s in shops[:3]]
    j = enter(w, "JOURNAL", {"day": "2026-02-01", "what": "By hand", "lines": [{"account": acc(w, "Office"), "debit": "1.00"}, {"account": acc(w, "Repairs"), "credit": "1.00"}]})
    s = enter(w, "OUT", out(w, "2026-02-01", "3.00", part(w, "Office", "1.00"), part(w, "Meals")))
    assert faults(many(ids, {"tag": "Depot"})) == {"reason": WHY}
    r = many(ids[:2], {"tag": "Depot"}, reason="Goods for the depot")
    assert (r["done"], r["same"], r["left"]) == (2, 0, [])
    r = many([*ids, {"id": j["id"]}, {"id": s["id"]}], {"tag": "Depot"}, reason="Goods for the depot")
    assert (r["done"], r["same"], [(x["number"], x["code"]) for x in r["left"]], [p["tag"] for p in rec(w, s["id"])["booking"]["parts"]]) == (2, 2, [(j["number"], "E-BOOKING-KIND")], ["Depot", "Depot"])
    r = many([{"id": s["id"], "account": acc(w, "Repairs")}, {**ids[0], "account": acc(w, "Repairs")}], reason="Another account")
    assert (r["done"], [(x["number"], x["code"], x["detail"].get("reason")) for x in r["left"]], last(w, rec(w, ids[0]["id"])["no"])[2][1]) == (1, [(s["number"], "E-BOOKING-KIND", "PARTS")], ("Repairs", 1000, 0, None))
    assert [no(many(*x)) for x in (([], {"tag": "a"}), ([ids[0]] * 201, {"tag": "a"}), ([{}], {"tag": "a"}), (ids, None), (ids, {"note": "a"}))] == [("E-INPUT", "rows")] * 3 + [("E-INPUT", "values"), ("E-INPUT", "note")]


# ---------------------------------------------------------------- 3. the list (R-263)
# 15.18
def test_the_list_filters_adds_up_and_reads_the_same_in_every_window(txn):
    w = firm(txn, "TXJ")
    all_, start = [], date(2026, 1, 2)
    for i in range(240):  # three a day from 2 January to 22 March
        all_.append(((start + timedelta(days=i // 3)).isoformat(), f"{'DEPOT' if i % 4 == 0 else 'MARKET'} {i:03d}", D(10 + i % 5), "Chequing"))
    for i in range(60):
        all_.append(((start + timedelta(days=i)).isoformat(), f"DEPOT CARD {i:02d}", D(5), "Corporate card"))
    for a, b in (("01-02", "01-31"), ("02-01", "02-28"), ("03-01", "03-31")):
        opening = 9000 - sum(x[2] for x in all_ if x[3] == "Chequing" and x[0] < f"2026-{a}")
        confirm(w, bank(w, f"2026-{a}", f"2026-{b}", [(d, t, f"-{m:.2f}") for d, t, m, o in all_ if o == "Chequing" and f"2026-{a}" <= d <= f"2026-{b}"], f"{opening:.2f}"))
    confirm(w, csv_import(w["bk"], w["card"], "2026-01-01", "2026-03-31", [(d, t, f"-{m:.2f}") for d, t, m, o in all_ if o == "Corporate card"], "0.00", "300.00")[1])
    first = lst(w)
    assert (first["count"], first["all"], first["clarify"], len(first["rows"]), first["offset"], first["state"], first["own_books"], first["may"]) == (300, 300, 300, 50, 0, "ACTIVE", True, True)
    assert D(first["sums"]["out"].replace(",", "")) == sum(x[2] for x in all_) and D((first["sums"].get("in") or "0").replace(",", "")) == 0
    days = [r["day"] for r in first["rows"]]
    assert days == sorted(days, reverse=True) and days[0] == "2026-03-22"
    # account, state, days and a word; the pages together hold each line once and add up to the sum above them
    f = {"account": money(w), "state": "CLARIFY", "from": "2026-01-15", "to": "2026-03-15", "q": "Market"}
    want = [x for x in all_ if x[3] == "Chequing" and "2026-01-15" <= x[0] <= "2026-03-15" and x[1].startswith("MARKET")]
    pages, r = [], lst(w, **f)
    assert (r["count"], r["account"]["name"], r["q"], r["from"], r["to"]) == (len(want), "Chequing", "market", "2026-01-15", "2026-03-15") and len(want) > 100
    for offset in range(0, r["count"], 50):
        pages += lst(w, offset=offset, **f)["rows"]
    assert sorted(x["says"] for x in pages) == sorted(x[1] for x in want) and D(r["sums"]["credit"].replace(",", "")) == sum(x[2] for x in want) == sum(D(x["credit"].replace(",", "")) for x in pages)
    assert lst(w, **f) == r  # the same address in a second window
    assert lst(w, offset=300)["rows"] == [] and lst(w, q="depot card 07")["count"] == 1 and lst(w, state="POSTED")["count"] == 0 and lst(w, fiscal_year=2026)["count"] == 300
    use(w, "DEPOT 000", part(w, "Office", tag="Depot"))
    r = lst(w, state="POSTED")
    assert (r["count"], r["clarify"], [(x["says"], x["state"], x["kind"], x["accounts"][0]["name"], x["tags"], x["paper"], x["out"]) for x in r["rows"]]) == (1, 299, [("DEPOT 000", "POSTED", "COST", "Office", ["Depot"], "MISSING", "10.00")])
    assert w["inst"].sql("SELECT tfai_home_waits(%s)", [w["bk"].cid])[0][0]["lines_clarify"] == 299


def test_the_list_finds_an_entry_by_who_what_tag_and_invoice(txn):
    w = firm(txn, "TXP")
    s = add(w, "SUPPLIER", "Lantern Goods")
    a = enter(w, "OUT", out(w, "2026-06-10", "31.00", part(w, "Office", tag="Spring"), party=s["id"], what="Lamps for the fair"))
    b = enter(w, "IN", {"day": "2026-06-11", "account": money(w), "amount": "1,250.00", "what": "Desk rent", "no_paper": "YES", "parts": [part(w, "Rent received")]})
    c = enter(w, "MOVE", {"day": "2026-06-12", "account": money(w), "to": money(w, "Corporate card"), "amount": "80.00"})
    found = lambda **p: [r["no"] for r in lst(w, **p)["rows"]]
    assert found() == [c["no"], b["no"], a["no"]]
    for p, want in (({"party": "lantern"}, [a]), ({"tag": "spring"}, [a]), ({"tag": "spr"}, []), ({"q": "LAMPS"}, [a]), ({"q": "1250"}, [b]), ({"q": "1,250.00"}, [b]), ({"q": a["number"]}, [a]), ({"paper": "MISSING"}, [a]), ({"paper": "NONE"}, [b]), ({"paper": "NOT_NEEDED"}, [c]),
                    ({"kind": "TRANSFER"}, [c]), ({"kind": "INCOME"}, [b]), ({"account": acc(w, "Office")}, [a]), ({"account": money(w)}, [c, b, a]), ({"from": "2026-06-11", "to": "2026-06-11"}, [b]), ({"since": "2026-07-10"}, [c, b, a]), ({"since": "2026-07-11"}, [])):
        assert found(**p) == [x["no"] for x in want], p
    r = lst(w)
    row = {x["no"]: x for x in r["rows"]}
    assert (row[a["no"]]["party"], row[a["no"]]["out"], row[a["no"]]["owner"], row[a["no"]]["pick"]) == ("Lantern Goods", "31.00", {"what": "BOOKING", "kind": "OUT", "id": a["id"]}, f"ID:{a['id']}")
    assert (row[b["no"]]["in"], row[c["no"]]["amount"], row[c["no"]].get("in"), row[c["no"]].get("pick")) == ("1,250.00", "80.00", None, None)
    assert ({k: r["sums"].get(k) for k in ("in", "out")}, r["tags"], r["missing"]) == ({"in": "1,250.00", "out": "31.00"}, ["Spring"], 1)
    for p, want in (({"state": "OPEN"}, "state"), ({"kind": "GIFT"}, "kind"), ({"paper": "LOST"}, "paper"), ({"from": "June"}, "from"), ({"since": "2026-02-30"}, "since"), ({"q": "x" * 121}, "q")):
        assert no(call(w, "entry_list", **p)) == ("E-INPUT", want), p
    assert (no(call(w, "entry_list", account=str(uuid.uuid4()))), no(call(w, "entry_list", id="999999"))) == (("E-NOT-FOUND", "account"), ("E-NOT-FOUND", "id"))


# ---------------------------------------------------------------- 4. years, rights and the AI (R-267, R-265)
# 15.26
def test_a_reviewed_year_asks_a_reason_and_a_closed_year_refuses(txn):
    w = firm(txn, "TXH")
    a = enter(w, "OUT", out(w, "2026-06-10", "15.00", part(w, "Office")))
    ask = "The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters."
    new, change = out(w, "2026-06-11", "16.00", part(w, "Office")), {"version_no": 1, "values": {"parts": [part(w, "Repairs")]}}
    reviewed(w)
    assert faults(say(w, "OUT", new)) == {"reason": ask} and review(w)[0] == "REVIEWED"
    b = enter(w, "OUT", new, reason="Found in the drawer")
    assert review(w) == ("WITHDRAWN", "Found in the drawer")
    enter(w, "OUT", out(w, "2026-06-12", "17.00", part(w, "Office")))  # the mark is gone: no reason is needed any more
    reviewed(w)
    assert faults(act(w, a, "CHANGE", **change)) == {"reason": WHY} and review(w)[0] == "REVIEWED"
    did(act(w, a, "CHANGE", **change, reason="It was a repair"))
    assert review(w) == ("WITHDRAWN", "It was a repair")
    reviewed(w)
    did(act(w, b, "VOID", reason="It was private"))
    assert review(w) == ("WITHDRAWN", "It was private")
    lock(w, "2026-01-01", "2026-12-31")
    got = faults(say(w, "OUT", new))
    assert set(got) == {"day"} and got["day"].startswith("The year 2026 is closed.")
    for x in (act(w, a, "CHANGE", version_no=2, values={"amount": "18.00"}, reason="Too late"), act(w, a, "VOID", reason="Too late")):
        assert (x["code"], x["period_end"]) == ("E-YEAR-LOCKED", "2026-12-31")
    r = rec(w, a["id"])
    assert (r["closed"], r["state"], last(w, a["no"])[:2]) == (True, "POSTED", (2, "POSTED"))


# 15.33
def test_an_ai_proposes_a_purpose_and_books_nothing(txn):
    w = firm(txn, "TXK")
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CLOUD HOSTING 06", "-56.50"), ("2026-06-06", "PARKING LOT", "-9.00")], "300.00"))
    host, lot = line(w, "CLOUD HOSTING 06"), line(w, "PARKING LOT")
    ask = lambda tool, **p: w["inst"].call(w["bk"].owner, tool, company_id=w["bk"].cid, **p)
    before = count(w, "tfai_entry")
    for p in ({"action": "RECORD", "kind": "OUT", "new_id": str(uuid.uuid4()), "line": host, "values": {"parts": [part(w, "Office")]}}, {"action": "MANY", "rows": [{"line": host}], "values": {"tag": "x"}}, {"action": "TRANSFER", "line": host, "other": lot}, {"action": "DOUBLE", "line": host, "other": lot}):
        assert ask("entry_do", **p)["code"] == "E-USER-ACTION-REQUIRED", p
    r = ask("entry_propose", lines=[{"line": host, "account": "Computer costs", "tax": "13", "what": "Hosting of the site"}, {"line": lot, "account": "Nothing like it"}, {"line": str(uuid.uuid4()), "account": "Office"}, {"line": lot, "account": "Office", "tax": "0"}])
    assert (r["outcome"], r["count"], [(x["row"], x["says"]) for x in r["left"]]) == ("RECORDED", 1, [(2, "Choose an account."), (3, "The line does not wait for a purpose."), (4, "Choose an entry of the list.")])
    assert (ask("entry_propose", lines=[{"line": host, "account": "Computer costs", "tax": "13", "what": "Hosting of the site"}])["outcome"], no(ask("entry_propose", lines=[])), no(ask("entry_propose", lines=[{"line": host, "amount": "1.00"}]))) == ("UNCHANGED", ("E-INPUT", "lines"), ("E-INPUT", "lines"))
    assert call(w, "entry_propose", lines=[{"line": host, "account": "Office"}])["code"] == "E-UNKNOWN-TOOL"
    assert (count(w, "tfai_entry"), kinds(w)) == (before, ["CLARIFY", "CLARIFY"])
    row = {x["says"]: x for x in lst(w)["rows"]}
    assert (row["CLOUD HOSTING 06"]["proposal"]["name"], row["CLOUD HOSTING 06"]["proposal"]["tax"], row["CLOUD HOSTING 06"]["proposal"]["by"], "proposal" in row["PARKING LOT"], row["PARKING LOT"]["pick"]) == ("Computer costs", "13", "AI", False, f"LINE:{lot}")
    f = form(w, line=host)
    assert (f["proposed"], f["items"][0]["account_name"], f["items"][0]["tax"], f["values"]["what"]) == ("AI", "Computer costs", "13", "Hosting of the site")
    # a person takes it over; the next line with the same words gets the same purpose proposed
    b = enter(w, "OUT", {"what": f["values"]["what"], "parts": [{"account": f["items"][0]["account"], "tax": "13"}]}, line=host)
    assert last(w, b["no"])[2] == [("Chequing", 0, 5650, None), ("Computer costs", 5000, 0, None), ("HST", 650, 0, "ITC_WAITS")]
    confirm(w, bank(w, "2026-07-01", "2026-07-09", [("2026-07-05", "CLOUD HOSTING 07", "-56.50")], "234.50"))
    n = rec(w, line(w, "CLOUD HOSTING 07"))
    assert (n["state"], n["proposal"]["account"]["name"], n["proposal"]["tax"], n["proposal"]["by"]) == ("CLARIFY", "Computer costs", "13", "LAST")


def test_a_company_with_its_books_in_wave_reads_the_page_and_writes_nothing(txn):
    n = {"inst": txn["inst"], "bk": Books(txn["inst"], "TXW")}
    r = lst(n)
    assert (r["own_books"], r["rows"], r["count"]) == (False, [], 0)
    x = call(n, "entry_do", action="RECORD", kind="OUT", new_id=str(uuid.uuid4()), values={"day": "2026-06-10", "amount": "1.00", "parts": [{}]})
    assert (x["code"], x["reason"], count(n, "tfai_entry")) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS", 0)


def test_the_user_of_a_cpa_reads_and_only_the_cpa_enters(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "txp")
    inst = w["inst"]
    year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w["K1"]])[0][0]
    inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["K1"], me(w, "ada")["id"], year])
    f = by(w, "ada", "entry_list", "K1", view="FORM", kind="JOURNAL")
    office, repairs = (next(a["id"] for a in f["choices"]["accounts"] if a["name"] == n) for n in ("Office", "Repairs"))
    v = {"day": "2026-01-05", "what": "Opening of the year", "lines": [{"account": office, "debit": "5.00"}, {"account": repairs, "credit": "5.00"}]}
    p = {"action": "RECORD", "kind": "JOURNAL", "values": v}
    r = by(w, "ada", "entry_do", "K1", new_id=str(uuid.uuid4()), **p)
    assert (r["outcome"], f["may"]) == ("RECORDED", True)
    assert by(w, "uma", "entry_do", "K1", new_id=str(uuid.uuid4()), **p)["code"] == "E-AUTH-ROLE"
    seen = by(w, "uma", "entry_list", "K1")
    assert (seen["may"], [x["says"] for x in seen["rows"]]) == (False, ["Opening of the year"]) and by(w, "uma", "entry_list", "K1", id=str(r["record"]["no"]))["record"]["total"] == "5.00"
    # another company of the same CPA stays closed to this user
    assert (by(w, "uma", "entry_list", "K2")["code"], by(w, "uma", "entry_do", "K2", new_id=str(uuid.uuid4()), **p)["code"]) == ("E-NOT-FOUND", "E-AUTH-ROLE")
