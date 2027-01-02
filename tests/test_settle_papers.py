# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: payments received, credits, refunds, receipts, statements of account and write-offs, and the bank lines that prove them (banking 0068:
settle_run.sql, settle_act.sql; R-258 to R-261; criteria 16.33 to 16.42; field rules F-496 to F-499). The pages have their tests in worker/test/settle.test.mjs.
Every name, number and amount is made up; every expected value is worked out here by hand."""
import json
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

import pytest

from .b19_world import Books
from .platform_world import platform
from .test_ledger_book import bank, lock
from .test_rights import by, me
from .test_sale_papers import HOME, NOW, Agent, act, count, customer, entry, invoice, leave, look, own_year, row, says, seen
from .test_trade_records import call, faults
from .test_wp01_settings import TAX, account, fiscal, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp11_calendar import step
from .test_wp13_invoices import by as reviewed
from .test_wp13_invoices import web
from .test_wp15_registers import made
from .test_wp18_gst import QUICK, lines

ANEW = "An invoice of the list is no longer open. Open this page again."
WHICH = "Enter which invoices are paid, or mark the money as paid ahead."
WHY = "Enter the reason, at least 3 characters."


@pytest.fixture(scope="module")
def pay(tmp_path_factory, bootstrapped):
    """A company registered for the GST/HST whose books of 2026 are kept here, without any bank statement; the books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "stl", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    return w


def company(w, name, usd=False, end="2026-12-31", eur=False, **year):
    """One more company of its own owner with the same settings: the program offers a bank line every open invoice of a company, so each group of bank lines has its own. Another fiscal year: its last day,
    and what tests/test_wp01_settings.py:fiscal takes."""
    inst, bk = w["inst"], Books(w["inst"], name)
    n = {"inst": inst, "bk": bk, "card": new_account(bk, "5511", kind="CARD", name="Corporate card")}
    if usd:
        n["usd"] = new_account(bk, "7777", currency="USD", name="US account")
    if eur:
        n["eur"] = new_account(bk, "8888", currency="EUR", name="EU account")
    now = web(n, "settings_get")["accepted"]
    p = profile(**{"F-010": f"CO-{name} Synthetic"})
    last4 = {bk.acct: "4321", n["card"]: "5511", n.get("usd"): "7777", n.get("eur"): "8888"}
    accounts = [{**account(a["account_id"], last4=last4[a["account_id"]]), **({"F-063": a["currency"]} if a["account_id"] in (n.get("usd"), n.get("eur")) else {}), **a} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], unresolved=[],
                content=dict(now["content"], profile=p, fiscal=fiscal(**year), tax={**TAX, "F-038": max(TAX["F-038"], p["F-016"])}, accounts=accounts))["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    web(n, "invoice_series_set", expense="P", income="Tam")
    own_year(n, end)
    return n


def money(w, name="Chequing"):
    """The own account of a bank account, a card or the cash."""
    return w["inst"].sql("SELECT id::text FROM tfai_chart_account WHERE company_id = %s AND name = %s AND special IN ('BANK', 'CARD', 'CASH') AND state = 'ACTIVE'", [w["bk"].cid, name])[0][0]


def form(w, kind, **p):
    return web(w, "settle_list", view="FORM", kind=kind, **p)


def shares(f):
    return [(i["id"], i["share"]) for i in f["invoices"] if i.get("share")]


def given(*pairs):
    return [{"invoice": r["id"], "amount": a} for r, a in pairs]


def tell(w, kind, values, **p):
    """One new record as the page sends it; the raw answer."""
    return call(w, "settle_do", action="RECORD", kind=kind, values=values, **{"new_id": str(uuid.uuid4()), **p})


def settle(w, kind, values, **p):
    r = tell(w, kind, values, **p)
    assert r.get("outcome") == "RECORDED", r
    return r["record"]


def do(w, r, action, **p):
    return call(w, "settle_do", id=r["id"], action=action, **p)


def did(r):
    assert r.get("outcome") == "RECORDED", r
    return r["record"]


def one(w, r):
    return web(w, "settle_list", id=r["id"])


def stand(w, r):
    x = seen(w, r)["record"]
    return x["state"], x["open"]


def balance(w, *names):
    """What stands on these accounts today; an amount above zero stands on the left."""
    return int(w["inst"].sql("SELECT coalesce(sum(l.debit_minor - l.credit_minor), 0) FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id "
                             "JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE e.company_id = %s AND a.name = ANY(%s) AND e.state = 'POSTED' "
                             "AND NOT EXISTS (SELECT 1 FROM tfai_entry x WHERE x.company_id = e.company_id AND x.entry_no = e.entry_no AND x.version_no > e.version_no)", [w["bk"].cid, list(names)])[0][0])


def last(w, no):
    """The newest version of an entry: its number, its state and its lines."""
    rows = w["inst"].sql("SELECT e.version_no, e.state, a.name, l.debit_minor, l.credit_minor, l.tax_code FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id "
                         "JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE e.company_id = %s AND e.entry_no = %s "
                         "AND e.version_no = (SELECT max(x.version_no) FROM tfai_entry x WHERE x.company_id = e.company_id AND x.entry_no = e.entry_no) ORDER BY l.line_no", [w["bk"].cid, no])
    return rows[0][0], rows[0][1], [tuple(r[2:]) for r in rows]


def line(w, says):
    """The bank line with this text."""
    return w["inst"].sql("SELECT id::text FROM tfai_txn_line WHERE company_id = %s AND description = %s", [w["bk"].cid, says])[0][0]


def offers(w, st):
    r = web(w, "line_confirm_list", statement_id=st["statement_id"])
    return {x["description"]: r["offers"][x["line_id"]] for x in r["lines"] if x["line_id"] in r.get("offers", {})}


def confirm(w, st, *takes):
    """All lines of a statement are confirmed at once; what stands in takes is confirmed together with the offer beside it."""
    r = web(w, "line_confirm_list", statement_id=st["statement_id"])
    marks = [x["mark"] + (f".{r['offers'][x['line_id']]['code']}" if x["description"] in takes else "") for x in r["lines"]]
    a = web(w, "line_confirm", statements=[{"statement_id": st["statement_id"], "lines": " ".join(marks)}])
    assert a["outcome"] == "RECORDED" and a["lines"] == len(marks), a
    return a


def waiting(w, **p):
    return {x["says"]: x for x in web(w, "settle_list", view="LINES", **p)["rows"]}


# ---------------------------------------------------------------- 1. payments that a person records (R-258)
# 16.33
def test_one_payment_goes_to_the_oldest_invoices_first_and_may_be_shared_otherwise(pay):
    c = customer(pay, "Thirty-three Works Ltd.", taxes=["GST_ZERO"])
    a, b = (leave(pay, invoice(pay, c, row("Work", p), date=d)) for p, d in (("400.00", "2026-05-01"), ("300.00", "2026-06-01")))
    v = {"customer": c["id"], "day": "2026-06-20", "account": money(pay), "amount": "600.00", "method": "ETRANSFER", "note": "Two invoices at once"}
    f = form(pay, "PAYMENT", values=v)
    assert (shares(f), f["proposed"], f["faults"], [(i["total"], i["left"]) for i in f["invoices"]]) == ([(a["id"], "400.00"), (b["id"], "200.00")], True, [], [("400.00", "400.00"), ("300.00", "300.00")])
    # a share above what is open is named beside its field, on the page and when it is recorded all the same
    much = {**v, "shares": given((a, "400.01"))}
    assert says(form(pay, "PAYMENT", values=much)["faults"]) == faults(tell(pay, "PAYMENT", much)) == {f"share.{a['id']}": "Only 400.00 is open."}
    before = balance(pay, "Chequing")
    r = settle(pay, "PAYMENT", {**v, "shares": given((a, "400.00"), (b, "200.00"))})
    assert (r["kind"], r["state"], r["version_no"], r["amount"], r["currency"], r["day"], r["account"], r["method"], r["proved"], r["origin"]) == ("PAYMENT", "POSTED", 1, "600.00", "CAD", "2026-06-20", "Chequing", "ETRANSFER", False, "PERSON")
    assert [(s["number"], s["amount"]) for s in r["shares"]] == [(a["number"], "400.00"), (b["number"], "200.00")] and "rest" not in r
    assert entry(pay, r["entry_no"]) == [("Chequing", 60000, 0, None), ("Customers owe us", 0, 40000, None), ("Customers owe us", 0, 20000, None)]
    assert (stand(pay, a), stand(pay, b), balance(pay, "Chequing") - before) == (("PAID", "0.00"), ("OVERDUE", "100.00"), 60000)
    assert [(x["no"], x["share"]) for x in seen(pay, a)["settle"]["rows"]] == [(r["no"], "400.00")]
    # shared otherwise: the same entry gets a second version
    new = {**v, "shares": given((a, "300.00"), (b, "300.00"))}
    assert faults(do(pay, r, "CHANGE", version_no=1, values=new)) == {"reason": WHY}
    n = did(do(pay, r, "CHANGE", version_no=1, values=new, reason="The customer wrote it so"))
    assert (n["version_no"], n["entry_no"], stand(pay, a), stand(pay, b)) == (2, r["entry_no"], ("OVERDUE", "100.00"), ("PAID", "0.00"))
    assert last(pay, r["entry_no"]) == (2, "POSTED", [("Chequing", 60000, 0, None), ("Customers owe us", 0, 30000, None), ("Customers owe us", 0, 30000, None)])
    s = one(pay, r)
    assert [(h["version_no"], h.get("reason"), [x["amount"] for x in h["shares"]]) for h in s["history"]] == [(2, "The customer wrote it so", ["300.00", "300.00"]), (1, None, ["400.00", "200.00"])]
    assert do(pay, r, "CHANGE", version_no=2, values=new)["outcome"] == "UNCHANGED"
    x = do(pay, r, "CHANGE", version_no=1, values=new, reason="From an old page")
    assert (x["code"], x["version_no"]) == ("E-STATE-TRANSITION", 2)
    # a payment by hand can be taken out; what it closed is open again
    assert faults(do(pay, r, "VOID", version_no=2)) == {"reason": WHY}
    x = did(do(pay, r, "VOID", version_no=2, reason="Entered twice"))
    assert (x["state"], last(pay, r["entry_no"])[:2], stand(pay, a), stand(pay, b), balance(pay, "Chequing")) == ("VOID", (3, "VOID"), ("OVERDUE", "400.00"), ("OVERDUE", "300.00"), before)
    assert do(pay, r, "VOID", reason="Entered twice")["outcome"] == "UNCHANGED" and do(pay, r, "CHANGE", version_no=3, values=v, reason="Again")["code"] == "E-SETTLE-STATE"


# 16.34
def test_money_above_the_invoice_is_a_credit_of_the_customer_and_never_income(pay):
    c = customer(pay, "Thirty-four Works Ltd.")
    a = leave(pay, invoice(pay, c, row("Work", "500.00"), date="2026-05-01"))
    income, before = balance(pay, "Sales and services"), balance(pay, "Customer deposits and credits")
    v = {"customer": c["id"], "day": "2026-06-20", "account": money(pay), "amount": "600.00"}
    r = settle(pay, "PAYMENT", {**v, "shares": given((a, "565.00"))})
    assert (r["rest"], entry(pay, r["entry_no"])) == ("35.00", [("Chequing", 60000, 0, None), ("Customers owe us", 0, 56500, None), ("Customer deposits and credits", 0, 3500, None)])
    b = leave(pay, invoice(pay, c, row("Extra", "100.00", taxes=["GST_ZERO"]), date="2026-07-01"))
    income -= 10000  # the new invoice, and nothing else, is income
    assert seen(pay, b)["settle"]["credit"] == "35.00" and balance(pay, "Sales and services") == income
    f = form(pay, "CREDIT_USE", invoice=b["id"])
    assert (shares(f), f["faults"], f["values"]["customer"], f["credits"]) == ([(b["id"], "35.00")], [], c["id"], [{"currency": "CAD", "amount": "35.00"}])
    u = settle(pay, "CREDIT_USE", {"customer": c["id"], "day": "2026-07-10", "currency": "CAD", "shares": given((b, "35.00"))})
    assert (stand(pay, b), entry(pay, u["entry_no"])) == (("PARTLY_PAID", "65.00"), [("Customer deposits and credits", 3500, 0, None), ("Customers owe us", 0, 3500, None)])
    assert "credit" not in seen(pay, b)["settle"] and (balance(pay, "Sales and services"), balance(pay, "Customer deposits and credits")) == (income, before)
    # a credit is used once, and the payment it came from stays while it is used
    assert faults(tell(pay, "CREDIT_USE", {"customer": c["id"], "day": "2026-07-10", "shares": given((b, "10.00"))})) == {"shares": "On this day only 0.00 of the credit is there."}
    x = do(pay, r, "VOID", version_no=1, reason="Entered twice")
    assert (x["code"], x["day"], x["left"]) == ("E-SETTLE-CREDIT", "2026-07-10", "CAD 35.00")
    did(do(pay, u, "VOID", version_no=1, reason="Not wanted"))
    did(do(pay, r, "VOID", version_no=1, reason="Entered twice"))
    assert (stand(pay, a), stand(pay, b), balance(pay, "Customer deposits and credits")) == (("OVERDUE", "565.00"), ("ISSUED", "100.00"), before)


def test_a_deposit_comes_before_the_invoice_and_carries_no_tax(pay):
    c = customer(pay, "Ahead Works Ltd.")
    hst = balance(pay, "HST")
    v = {"customer": c["id"], "day": "2026-06-01", "account": money(pay, "Cash"), "amount": "113.00", "method": "CASH"}
    r = settle(pay, "PAYMENT", v)
    assert (r["rest"], r["account"], entry(pay, r["entry_no"]), balance(pay, "HST")) == ("113.00", "Cash", [("Cash", 11300, 0, None), ("Customer deposits and credits", 0, 11300, None)], hst)
    a = leave(pay, invoice(pay, c, row("Work", "200.00"), date="2026-06-15"))
    # with an open invoice the program asks whether the money belongs to it
    assert faults(tell(pay, "PAYMENT", {**v, "day": "2026-06-20", "shares": []})) == {"shares": WHICH}
    n = settle(pay, "PAYMENT", {**v, "day": "2026-06-20", "shares": [], "deposit": "YES"})
    assert n["rest"] == "113.00" and seen(pay, a)["settle"]["credit"] == "226.00"
    # on an earlier day only what had come in by then is there
    assert faults(tell(pay, "CREDIT_USE", {"customer": c["id"], "day": "2026-06-16", "shares": given((a, "200.00"))})) == {"shares": "On this day only 113.00 of the credit is there."}
    settle(pay, "CREDIT_USE", {"customer": c["id"], "day": "2026-06-20", "shares": given((a, "226.00"))})
    assert stand(pay, a) == ("PAID", "0.00") and balance(pay, "HST") == hst - 2600


def test_the_same_press_and_two_devices_record_a_payment_once(pay):
    c = customer(pay, "Twice Works Ltd.")
    a = leave(pay, invoice(pay, c, row("Work", "100.00"), date="2026-06-01"))
    v = {"customer": c["id"], "day": "2026-06-20", "account": money(pay), "amount": "113.00", "shares": given((a, "113.00"))}
    new = str(uuid.uuid4())
    r = tell(pay, "PAYMENT", v, new_id=new)
    again = tell(pay, "PAYMENT", v, new_id=new)
    assert (r["outcome"], again["outcome"], again["record"]["no"], again["record"]["id"]) == ("RECORDED", "UNCHANGED", r["record"]["no"], new)
    b = leave(pay, invoice(pay, c, row("Work", "200.00"), date="2026-06-01"))
    v = {**v, "amount": "226.00", "shares": given((b, "226.00"))}
    with ThreadPoolExecutor(2) as pool:
        both = sorted(pool.map(lambda _: tell(pay, "PAYMENT", v), range(2)), key=lambda x: x.get("outcome", ""))
    assert both[1]["outcome"] == "RECORDED" and faults(both[0]) == {"shares": ANEW}
    assert stand(pay, b) == ("PAID", "0.00") and [x["no"] for x in seen(pay, b)["settle"]["rows"]] == [both[1]["record"]["no"]]


# ---------------------------------------------------------------- 2. the bank statement proves a payment (R-259)
# 16.35
def test_a_payment_by_hand_and_its_bank_line_are_one_entry(pay):
    w = company(pay, "STA")
    c = customer(w, "Thirty-five Works Ltd.")
    a, b, d = (leave(w, invoice(w, c, row("Work", p), date=on)) for p, on in (("500.00", "2026-05-01"), ("200.00", "2026-05-10"), ("300.00", "2026-05-15")))
    v = {"customer": c["id"], "account": money(w)}
    p1 = settle(w, "PAYMENT", {**v, "day": "2026-05-03", "amount": "565.00", "shares": given((a, "565.00"))})
    p2 = settle(w, "PAYMENT", {**v, "day": "2026-05-12", "amount": "226.00", "shares": given((b, "226.00"))})
    assert (p1["proved"], p2["proved"], balance(w, "Chequing")) == (False, False, 79100)
    assert web(w, "sale_list", kind="INVOICE")["sums"]["days"] == 2  # both were paid two days after their date
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-05", "E-TRANSFER ONE", "565.00"), ("2026-05-14", "E-TRANSFER TWO", "226.00"), ("2026-05-20", "E-TRANSFER THREE", "339.00")], "0.00")
    o = offers(w, st)
    assert {k: (x["kind"], x["id"], x["customer"]) for k, x in o.items()} == {"E-TRANSFER ONE": ("PAYMENT", p1["id"], c["name"]), "E-TRANSFER TWO": ("PAYMENT", p2["id"], c["name"]), "E-TRANSFER THREE": ("INVOICE", d["id"], c["name"])}
    assert (o["E-TRANSFER ONE"]["code"], o["E-TRANSFER THREE"]["number"]) == (f"P{p1['no']}", d["number"])
    confirm(w, st, "E-TRANSFER ONE")
    s = one(w, p1)["record"]
    assert (s["proved"], s["version_no"], s["line"]["day"], s["line"]["id"], s["entry_no"], last(w, s["entry_no"])[0]) == (True, 1, "2026-05-05", line(w, "E-TRANSFER ONE"), p1["entry_no"], 1)  # one entry, two proofs
    # the two other lines are in the books of the bank already, and the program asks what they are
    rest = waiting(w)
    assert {k: (x["offer"]["kind"], x["offer"]["id"]) for k, x in rest.items()} == {"E-TRANSFER TWO": ("PAYMENT", p2["id"]), "E-TRANSFER THREE": ("INVOICE", d["id"])} and balance(w, "Chequing") == 79100 + 22600 + 33900
    assert (balance(w, "To be clarified"), web(w, "settle_list")["sums"]["unproved"], web(w, "settle_list")["sums"]["lines"]) == (-56500, 1, 2)
    two, three = line(w, "E-TRANSFER TWO"), line(w, "E-TRANSFER THREE")
    x = tell(w, "PAYMENT", {**v, "deposit": "YES"}, line=two)
    assert (x["code"], x["reason"], [i["id"] for i in x["items"]]) == ("E-SETTLE-LINE", "RECORDED", [p2["id"]])
    assert [(y["line"], y["day"], y["amount"]) for y in one(w, p2)["fits"]] == [(two, "2026-05-14", "226.00")]
    n = did(do(w, p2, "PROVE", line=two))
    assert (n["proved"], n["version_no"], n["entry_no"], last(w, p2["entry_no"])[1]) == (True, 2, rest["E-TRANSFER TWO"]["booked"], "VOID")
    assert last(w, n["entry_no"]) == (2, "POSTED", [("Chequing", 22600, 0, None), ("Customers owe us", 0, 22600, None)]) and stand(w, b) == ("PAID", "0.00")
    assert do(w, p2, "PROVE", line=two)["outcome"] == "UNCHANGED" and do(w, p2, "PROVE", line=three)["code"] == "E-SETTLE-PROVED"
    # typed by hand although the bank shows it: the page names the line; then the line itself becomes the payment
    v = {**v, "day": "2026-05-20", "amount": "339.00", "shares": given((d, "339.00"))}
    x = tell(w, "PAYMENT", v)
    assert (x["code"], x["reason"], [(i["line"], i["day"], i["amount"]) for i in x["items"]]) == ("E-SETTLE-LINE", "FITS", [(three, "2026-05-20", "339.00")])
    r = settle(w, "PAYMENT", v, line=three)
    assert (r["proved"], r["origin"], r["entry_no"], last(w, r["entry_no"])) == (True, "PERSON", rest["E-TRANSFER THREE"]["booked"], (2, "POSTED", [("Chequing", 33900, 0, None), ("Customers owe us", 0, 33900, None)]))
    assert (balance(w, "Chequing"), balance(w, "To be clarified"), balance(w, "Customers owe us"), waiting(w)) == (113000, 0, 0, {})
    x = tell(w, "PAYMENT", {"customer": c["id"], "deposit": "YES"}, line=three)
    assert (x["code"], x["reason"]) == ("E-SETTLE-LINE", "USED")
    # the review of the invoices sees the same payments
    web(w, "invoice_reconcile", fiscal_year=2026, side="INCOME")
    assert {k[1]: x["payment"] for k, x in reviewed(w, "INCOME").items()} == {a["number"]: "PAID", b["number"]: "PAID", d["number"]: "PAID"}


def test_two_equal_payments_by_hand_wait_until_a_person_says_which_one_the_line_is(pay):
    w = company(pay, "STB")
    c = customer(w, "Equal Works Ltd.")
    v = {"customer": c["id"], "account": money(w), "amount": "40.00"}
    p1, p2 = (settle(w, "PAYMENT", {**v, "day": d}) for d in ("2026-05-10", "2026-05-11"))
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-12", "DEPOSIT ONE", "40.00"), ("2026-05-13", "DEPOSIT TWO", "40.00")], "0.00")
    assert {k: (x.get("code"), x.get("several")) for k, x in offers(w, st).items()} == {"DEPOSIT ONE": (None, 2), "DEPOSIT TWO": (None, 2)}
    confirm(w, st)
    rest = waiting(w)
    assert {k: ("booked" in x, [y["id"] for y in x["several"]]) for k, x in rest.items()} == {"DEPOSIT ONE": (False, [p1["id"], p2["id"]]), "DEPOSIT TWO": (False, [p1["id"], p2["id"]])} and balance(w, "Chequing") == 8000
    n = did(do(w, p1, "PROVE", line=rest["DEPOSIT ONE"]["id"]))
    assert (n["proved"], n["version_no"], n["entry_no"], last(w, n["entry_no"])[0], balance(w, "Chequing")) == (True, 1, p1["entry_no"], 1, 8000)
    # the second line is something else: it is booked and waits under "To be clarified"
    two = rest["DEPOSIT TWO"]["id"]
    assert (call(w, "settle_do", action="ASIDE", line=two)["outcome"], call(w, "settle_do", action="ASIDE", line=two)["outcome"], balance(w, "Chequing"), balance(w, "To be clarified")) == ("RECORDED", "UNCHANGED", 12000, -4000)
    did(do(w, p2, "VOID", version_no=1, reason="It never came"))
    assert (balance(w, "Chequing"), balance(w, "Customer deposits and credits")) == (8000, -4000)


# 16.36
def test_two_invoices_of_the_same_amount_are_never_chosen_in_silence(pay):
    w = company(pay, "STC")
    c = customer(w, "Granite Studio Ltd.")
    a, b, d, e = (leave(w, invoice(w, c, row("Work", p), date=on)) for p, on in (("100.00", "2026-05-01"), ("100.00", "2026-05-02"), ("200.00", "2026-05-03"), ("200.00", "2026-05-04")))
    numbered = f"DEPOSIT {e['number'].upper().replace('-', ' ')}"
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-06", "E-TRANSFER GRANITE STUDIO", "113.00"), ("2026-05-07", numbered, "226.00")], "0.00")
    assert {k: x["id"] for k, x in offers(w, st).items()} == {numbered: e["id"]}  # the number in the text says which of the two it is
    confirm(w, st, numbered)
    assert (stand(w, d), stand(w, e)) == (("OVERDUE", "226.00"), ("PAID", "0.00"))
    x = waiting(w)["E-TRANSFER GRANITE STUDIO"]
    assert "offer" not in x and last(w, x["booked"]) == (1, "POSTED", [("Chequing", 11300, 0, None), ("To be clarified", 0, 11300, None)])
    assert (stand(w, a), stand(w, b)) == (("OVERDUE", "113.00"), ("OVERDUE", "113.00"))
    f = form(w, "PAYMENT", line=x["id"])
    assert (f["values"]["customer"], f["values"]["amount"], f["ask"], shares(f), says(f["faults"])) == (c["id"], "113.00", "WHICH", [], {"shares": WHICH})
    assert (f["line"]["day"], f["line"]["amount"], f["line"]["account"]) == ("2026-05-06", "113.00", "Chequing")
    r = settle(w, "PAYMENT", {"customer": c["id"], "shares": given((b, "113.00"))}, line=x["id"])
    assert (r["entry_no"], r["day"], stand(w, a), stand(w, b), waiting(w)) == (x["booked"], "2026-05-06", ("OVERDUE", "113.00"), ("PAID", "0.00"), {})


# 16.37
def test_a_difference_is_a_bank_fee_or_stays_open_and_never_disappears(pay):
    w = company(pay, "STD")
    c = customer(w, "Cedar Mill Inc.")
    a = leave(w, invoice(w, c, row("Work", "1000.00"), date="2026-05-01"))
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-08", "WIRE CEDAR MILL", "1115.00")], "0.00")
    assert offers(w, st) == {}
    confirm(w, st)
    x = waiting(w)["WIRE CEDAR MILL"]
    f = form(w, "PAYMENT", line=x["id"])
    says_so = {"difference": "The shares add up to 1,130.00, the payment is 1,115.00."}
    assert (f["values"]["customer"], shares(f), f["ask"], f["figures"]["over"], says(f["faults"])) == (c["id"], [(a["id"], "1130.00")], "DIFFERENCE", "15.00", says_so)
    v = {"customer": c["id"], "shares": given((a, "1130.00"))}
    assert faults(tell(w, "PAYMENT", v, line=x["id"])) == says_so
    f = form(w, "PAYMENT", line=x["id"], values={**v, "difference": "FEE"})
    assert (f["figures"]["fee"], f["faults"]) == ("15.00", [])
    r = settle(w, "PAYMENT", {**v, "difference": "FEE"}, line=x["id"])
    assert last(w, r["entry_no"])[2] == [("Chequing", 111500, 0, None), ("Bank fees and interest", 1500, 0, None), ("Customers owe us", 0, 113000, None)]
    assert (r["fee"], stand(w, a), balance(w, "Chequing"), balance(w, "Bank fees and interest")) == ("15.00", ("PAID", "0.00"), 111500, 1500)
    # the other answer: the 15.00 stay open. The line goes back to "To be clarified" first and keeps its entry
    assert faults(do(w, r, "BACK", version_no=1)) == {"reason": WHY}
    n = did(do(w, r, "BACK", version_no=1, reason="It was no fee"))
    assert (n["state"], last(w, r["entry_no"])[1:], stand(w, a), balance(w, "Bank fees and interest")) == ("VOID", ("POSTED", [("Chequing", 111500, 0, None), ("To be clarified", 0, 111500, None)]), ("OVERDUE", "1,130.00"), 0)
    r2 = settle(w, "PAYMENT", {**v, "difference": "OPEN"}, line=x["id"])
    assert (r2["entry_no"], [s["amount"] for s in r2["shares"]], last(w, r2["entry_no"])[2]) == (r["entry_no"], ["1,115.00"], [("Chequing", 111500, 0, None), ("Customers owe us", 0, 111500, None)])
    assert (stand(w, a), balance(w, "Chequing"), balance(w, "Customers owe us")) == (("OVERDUE", "15.00"), 111500, 1500)
    # a fee that is no fee: above 100.00 and above a tenth of the payment
    b = leave(w, invoice(w, c, row("Work", "1000.00"), date="2026-06-01"))
    y = {"customer": c["id"], "day": "2026-06-20", "account": money(w), "amount": "1000.00", "difference": "FEE", "shares": given((b, "1130.00"))}
    assert faults(tell(w, "PAYMENT", y)) == {"difference": "A bank fee of 130.00 is too high for this payment. Lower a share."}


# 16.38
def test_a_proved_payment_stays_but_can_go_to_another_invoice(pay):
    w = company(pay, "STE")
    c = customer(w, "Thirty-eight Works Ltd.")
    a, b = (leave(w, invoice(w, c, row("Work", p), date=d)) for p, d in (("500.00", "2026-05-01"), ("600.00", "2026-05-02")))
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-06", "E-TRANSFER IN", "565.00")], "0.00")
    confirm(w, st, "E-TRANSFER IN")
    r = web(w, "settle_list")["rows"][0]
    assert (r["origin"], r["proved"], [s["number"] for s in r["shares"]], stand(w, a)) == ("BANK", True, [a["number"]], ("PAID", "0.00"))
    x = do(w, r, "VOID", version_no=1, reason="Take it out")
    assert (x["code"], x["number"], x["line"]) == ("E-SETTLE-PROVED", r["no"], line(w, "E-TRANSFER IN"))
    v = {"customer": c["id"], "shares": given((b, "565.00")), "day": "2026-06-30", "amount": "1.00"}  # day and amount are those of the bank, whatever is sent
    assert faults(do(w, r, "CHANGE", version_no=1, values=v)) == {"reason": WHY}
    n = did(do(w, r, "CHANGE", version_no=1, values=v, reason="It paid the second one"))
    assert (n["version_no"], n["day"], n["amount"], n["proved"], stand(w, a), stand(w, b)) == (2, "2026-05-06", "565.00", True, ("OVERDUE", "565.00"), ("OVERDUE", "113.00"))
    assert [(h["version_no"], h.get("reason"), h["shares"][0]["number"]) for h in one(w, r)["history"]] == [(2, "It paid the second one", b["number"]), (1, None, a["number"])]
    # one bank line, one entry that stands, whatever happened to it
    assert w["inst"].sql("SELECT count(DISTINCT e.entry_no) FROM tfai_entry e JOIN tfai_entry_source s ON s.company_id = e.company_id AND s.entry_no = e.entry_no WHERE s.source_id = %s AND e.state = 'POSTED'", [line(w, "E-TRANSFER IN")]) == [(1,)]
    assert balance(w, "Chequing") == 56500
    x = call(w, "line_correct", statement_id=st["statement_id"], reason="Read wrongly", lines=[{"line_no": 1, "version_no": 1, "amount": "564.00"}])
    assert x["code"] == "E-LINE-USED", x


# 16.39
def test_a_refund_lowers_the_credit_and_is_no_cost(pay):
    w = company(pay, "STF")
    c = customer(w, "Thirty-nine Works Ltd.")
    a = leave(w, invoice(w, c, row("Machine", "100.00"), date="2026-05-01"))
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-06", "E-TRANSFER IN", "113.00")], "0.00")
    confirm(w, st, "E-TRANSFER IN")
    n = act(w, a, "CREDIT", reason="It came back")["record"]
    assert (n["total"], balance(w, "Customer deposits and credits"), balance(w, "Customers owe us")) == ("113.00", -11300, 0)
    f = form(w, "REFUND", credit_note=n["id"])
    assert (f["values"]["customer"], f["values"]["credit_note"], f["values"]["amount"], f["faults"]) == (c["id"], n["id"], "113.00", [])
    v = {"customer": c["id"], "credit_note": n["id"], "day": "2026-07-10", "account": money(w), "amount": "113.00", "method": "ETRANSFER"}
    r = settle(w, "REFUND", v)
    assert (entry(w, r["entry_no"]), r["credit_note"], balance(w, "Customer deposits and credits")) == ([("Customer deposits and credits", 11300, 0, None), ("Chequing", 0, 11300, None)], n["number"], 0)
    assert faults(tell(w, "REFUND", v)) == {"amount": "On this day only 0.00 of the credit is there."}
    assert faults(tell(w, "REFUND", {**v, "account": None})) == {"account": "Choose the account of the money."}
    st = bank(w, "2026-06-01", "2026-07-10", [("2026-07-10", "E-TRANSFER OUT", "-113.00")], "113.00")
    assert {k: (x["kind"], x["id"]) for k, x in offers(w, st).items()} == {"E-TRANSFER OUT": ("REFUND", r["id"])}
    confirm(w, st, "E-TRANSFER OUT")
    assert (one(w, r)["record"]["proved"], balance(w, "Chequing"), balance(w, "To be clarified")) == (True, 0, 0)
    # no cost and no income is left of it: the sale is turned round by its credit note
    assert w["inst"].sql("SELECT coalesce(sum(l.debit_minor - l.credit_minor), 0)::int, count(*) FILTER (WHERE a.grp = 'EXPENSE') FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id "
                         "JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE e.company_id = %s AND a.grp IN ('INCOME', 'EXPENSE')", [w["bk"].cid]) == [(0, 0)]


def test_a_corrected_bank_line_leaves_the_books_until_it_is_confirmed_again(pay):
    w = company(pay, "STG")
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-05", "UNKNOWN MONEY", "50.00"), ("2026-05-06", "BANK CHARGE", "-5.00")], "0.00")
    assert balance(w, "Chequing") == 0  # before a person confirmed them, they count nowhere
    confirm(w, st)
    no = [r[0] for r in w["inst"].sql("SELECT entry_no FROM tfai_entry WHERE company_id = %s ORDER BY entry_no", [w["bk"].cid])]
    assert [last(w, n)[1:] for n in no] == [("POSTED", [("Chequing", 5000, 0, None), ("To be clarified", 0, 5000, None)]), ("POSTED", [("Chequing", 0, 500, None), ("To be clarified", 500, 0, None)])]
    web(w, "line_correct", statement_id=st["statement_id"], reason="The name on the paper", lines=[{"line_no": 1, "version_no": 1, "description": "KNOWN MONEY"}])
    assert (last(w, no[0])[1], balance(w, "Chequing"), balance(w, "To be clarified")) == ("VOID", -500, 500)
    confirm(w, st)
    assert (last(w, no[0])[:2], balance(w, "Chequing"), count(w, "tfai_entry")) == ((3, "POSTED"), 4500, 4)


# ---------------------------------------------------------------- 3. other currencies (R-258)
def test_a_payment_in_another_currency_books_the_difference_of_the_two_rates(pay):
    w = company(pay, "STH", usd=True)
    w["inst"].bank_rates(("USD", "2026-05-04", "1.4"), ("USD", "2026-06-10", "1.42"), ("USD", "2026-07-10", "1.45"))
    c = customer(w, "Nevada Works Inc.", currency="USD", taxes=["GST_ZERO"])
    a, b, d = (leave(w, invoice(w, c, row(f"Work {n}", "1000.00"), date="2026-05-04")) for n in (1, 2, 3))
    v = {"customer": c["id"], "day": "2026-06-10", "account": money(w, "US account")}
    r = settle(w, "PAYMENT", {**v, "amount": "1000.00", "shares": given((a, "1000.00"))})
    assert (r["currency"], r["cad"], r["rate"], r["exchange"], entry(w, r["entry_no"])) == ("USD", "1,420.00", "1.42", "20.00", [("US account", 142000, 0, None), ("Customers owe us", 0, 140000, None), ("Exchange differences", 0, 2000, None)])
    # two parts at two rates: 400 at 1.42 and 600 at 1.45 for an invoice at 1.40
    p, q = (settle(w, "PAYMENT", {**v, "day": day, "amount": x, "shares": given((b, x))}) for day, x in (("2026-06-10", "400.00"), ("2026-07-10", "600.00")))
    assert [entry(w, x["entry_no"]) for x in (p, q)] == [[("US account", 56800, 0, None), ("Customers owe us", 0, 56000, None), ("Exchange differences", 0, 800, None)],
                                                         [("US account", 87000, 0, None), ("Customers owe us", 0, 84000, None), ("Exchange differences", 0, 3000, None)]]
    # Canadian money for an invoice in US dollars
    chequing = {**v, "account": money(w)}
    x = settle(w, "PAYMENT", {**chequing, "amount": "1420.00", "shares": given((d, "1000.00"))})
    assert (x["currency"], x["share_currency"], x["shares"][0]["amount"], entry(w, x["entry_no"])) == ("CAD", "USD", "1,000.00", [("Chequing", 142000, 0, None), ("Customers owe us", 0, 140000, None), ("Exchange differences", 0, 2000, None)])
    assert [stand(w, y) for y in (a, b, d)] == [("PAID", "0.00")] * 3 and balance(w, "Customers owe us") == 0
    e = leave(w, invoice(w, c, row("Work 5", "100.00"), date="2026-07-10"))
    # an amount that has nothing to do with the shares: 100 US dollars are worth 145.00 on that day
    assert faults(tell(w, "PAYMENT", {**chequing, "day": "2026-07-10", "amount": "100.00", "shares": given((e, "100.00"))})) == {"amount": "The payment is worth 100.00 CAD, the shares 145.00 CAD on this day. Change a share or the amount."}
    # a credit keeps the value at which it came in: 142.00 pay an invoice of 145.00, and 3.00 are the difference of the rates
    settle(w, "PAYMENT", {**v, "amount": "100.00", "deposit": "YES", "shares": []})
    u = settle(w, "CREDIT_USE", {"customer": c["id"], "day": "2026-07-10", "currency": "USD", "shares": given((e, "100.00"))})
    assert entry(w, u["entry_no"]) == [("Customer deposits and credits", 14200, 0, None), ("Customers owe us", 0, 14500, None), ("Exchange differences", 300, 0, None)]
    assert (stand(w, e), balance(w, "Customer deposits and credits"), balance(w, "Customers owe us")) == (("PAID", "0.00"), 0, 0)


def test_a_bank_line_without_a_rate_is_booked_by_the_daily_run_when_the_rate_is_there(pay):
    w = company(pay, "STI", usd=True)
    _, st = csv_import(w["bk"], w["usd"], "2026-01-01", "2026-01-31", [("2026-01-05", "WIRE IN", "100.00")], "0.00", "100.00")
    assert st["ok"], st
    confirm(w, st)
    assert (count(w, "tfai_entry"), waiting(w)["WIRE IN"].get("booked")) == (0, None)
    w["inst"].bank_rates(("USD", "2026-01-05", "1.35"))
    assert step(w["inst"], "TICK")["ok"]
    assert (balance(w, "US account"), balance(w, "To be clarified"), "booked" in waiting(w)["WIRE IN"]) == (13500, -13500, True)
    step(w["inst"], "TICK")
    assert count(w, "tfai_entry") == 1


# ---------------------------------------------------------------- 4. receipts and statements of account (R-258, R-260)
# 16.40
def test_the_receipt_and_both_statements_of_a_customer_add_up_to_the_same_balance(pay):
    c = customer(pay, "Forty Works Ltd.", email="forty@synthetic.invalid")
    a = leave(pay, invoice(pay, c, row("Work", "1000.00"), date="2026-05-04"))   # due on 3 June
    v = {"customer": c["id"], "account": money(pay)}
    settle(pay, "PAYMENT", {**v, "day": "2026-05-20", "amount": "500.00", "shares": given((a, "500.00"))})
    b = leave(pay, invoice(pay, c, row("Work", "200.00"), date="2026-06-15"))   # due on 15 July
    r = settle(pay, "PAYMENT", {**v, "day": "2026-07-02", "amount": "130.00", "shares": given((a, "130.00"))})
    s = web(pay, "customer_statement", customer=c["id"], view="PERIOD", **{"from": "2026-06-01"})
    assert (s["opening"], [(x["day"], x["kind"], x["amount"], x["balance"]) for x in s["rows"]], s["closing"]) == ("630.00", [("2026-06-15", "INVOICE", "226.00", "856.00"), ("2026-07-02", "RECEIVED", "-130.00", "726.00")], "726.00")
    s = web(pay, "customer_statement", customer=c["id"], view="PERIOD")
    assert (s["from"], s["to"], s["opening"], len(s["rows"]), s["closing"]) == ("2026-01-01", "2026-07-10", "0.00", 4, "726.00")
    assert ({x["number"]: x["id"] for x in s["rows"] if x["kind"] == "INVOICE"}, [x["id"] for x in s["rows"]][-1], s["files"]) == ({a["number"]: a["id"], b["number"]: b["id"]}, r["id"], [])
    o = web(pay, "customer_statement", customer=c["id"])
    assert (o["view"], o["open"], o["closing"], o["ages"]) == ("OPEN", "726.00", "726.00", [{"key": "NOT_DUE", "value": "226.00"}, {"key": "D60", "value": "500.00"}])
    assert [(x["number"], x["due"], x.get("late"), x["open"]) for x in o["rows"]] == [(a["number"], "2026-06-03", 37, "500.00"), (b["number"], "2026-07-15", None, "226.00")]
    k = web(pay, "settle_list", view="CUSTOMER", customer=c["id"])
    assert k["sums"] == [{"currency": "CAD", "open": "726.00", "overdue": "500.00", "paid": "630.00"}] and (k["papers_all"], k["rows_all"]) == (2, 2)
    assert o["mail"]["to"] == "forty@synthetic.invalid" and "CAD 726.00 is open" in o["mail"]["body"]
    m = one(pay, r)["mail"]
    assert m["subject"] == f"Receipt for invoice {a['number']}" and "We received CAD 130.00 on" in m["body"] and "CAD 500.00 is still open" in m["body"]
    for p, want in (({"from": "2026-13-01"}, {"from": "Enter a day in the form 2026-07-15."}), ({"to": "2026-07-11"}, {"to": "A statement cannot end in the future."}), ({"from": "2026-07-02", "to": "2026-07-01"}, {"from": "The first day is after the last day."})):
        assert faults(call(pay, "customer_statement", customer=c["id"], view="PERIOD", **p)) == want
    # the papers: ordered once, however often the button is pressed
    name, period = f"Receipt-{r['no']:04d}", f"Statement-{c['no']}-2026-06-01-2026-07-10-CAD"
    n = lambda like: pay["inst"].sql("SELECT count(*) FROM tfai_output WHERE company_id = %s AND name LIKE %s", [pay["bk"].cid, like + "%"])[0][0]
    agent = Agent(pay)
    for _ in range(2):
        assert do(pay, r, "PAPER")["state"] == "REQUESTED"
    assert (n(name), one(pay, r)["output"]["state"]) == (1, "REQUESTED")
    x, spec = (lambda o: (o, json.loads(o["spec"])))(agent.order(name))
    assert (x["formats"], x["path"], spec["title"], spec["sheets"][0]["rows"]) == (["PDF"], "50-Corp-Reports/2026/Receipts", f"Receipt {r['no']:04d}", [[a["number"], "2026-05-04", 113000, 13000, 50000]])
    assert (spec["sale"]["table"]["rows"], spec["sale"]["sums"]) == ([[a["number"], "2026-05-04", "1,130.00", "130.00", "500.00"]], [{"key": "RECEIVED", "value": "130.00"}])
    agent.write(x)
    for _ in range(2):
        assert call(pay, "settle_do", action="STATEMENT", customer=c["id"], view="PERIOD", **{"from": "2026-06-01", "to": "2026-07-10"})["state"] == "REQUESTED"
    assert n(period) == 1
    x, spec = (lambda o: (o, json.loads(o["spec"])))(agent.order(period))
    assert (x["path"], [y[3:] for y in spec["sheets"][0]["rows"]], spec["sale"]["sums"]) == ("50-Corp-Reports/2026/Statements", [[22600, 85600], [-13000, 72600]], [{"key": "CLOSING", "value": "726.00"}])
    agent.write(x)
    s = one(pay, r)
    assert (s["output"]["state"], len(s["output"]["files"]), do(pay, r, "PAPER")["state"], n(name)) == ("WRITTEN", 1, "WRITTEN", 1)
    # another method stands on the receipt: the old paper stays, the new one gets the next name
    did(do(pay, r, "CHANGE", version_no=1, reason="It was a cheque", values={**v, "day": "2026-07-02", "amount": "130.00", "method": "CHEQUE", "shares": given((a, "130.00"))}))
    assert "output" not in one(pay, r) and do(pay, r, "PAPER")["state"] == "REQUESTED" and n(f"{name}-v2") == 1


# 16.42
def test_the_reminder_stands_on_home_from_its_day_until_the_invoice_is_paid(pay):
    w = company(pay, "STJ")
    look(w, remind=[7])
    c = customer(w, "Forty-two Works Ltd.", email="late@synthetic.invalid")
    r = leave(w, invoice(w, c, row("Work", "100.00"), terms="10"))  # due on 20 July
    waits = lambda: w["inst"].sql("SELECT tfai_home_waits(%s)", [w["bk"].cid])[0][0].get("sale_reminders") or 0
    try:
        at(w["inst"], datetime(2026, 7, 26, 15, tzinfo=timezone.utc))
        assert waits() == 0 and "due" not in seen(w, r)["remind"]
        at(w["inst"], datetime(2026, 7, 27, 15, tzinfo=timezone.utc))
        s = seen(w, r)["remind"]
        assert (waits(), s["due"], s["mail"]["to"]) == (1, "2026-07-27", "late@synthetic.invalid")
        settle(w, "PAYMENT", {"customer": c["id"], "day": "2026-07-27", "account": money(w), "amount": "113.00", "shares": given((r, "113.00"))})
        assert (waits(), stand(w, r)) == (0, ("PAID", "0.00")) and not web(w, "sale_list", kind="INVOICE", state="REMIND")["rows"]
    finally:
        at(w["inst"], NOW)


# ---------------------------------------------------------------- 5. an invoice that is not paid any more (R-261)
OFF = {"reported": "YES", "arms_length": "YES", "uncollectable": "YES", "why": "The customer is bankrupt"}


def half_paid(w, name):
    """An invoice of 1,130.00 of 15 April, 565.00 of it paid on 10 May; what a write-off of it on 30 June says."""
    c = customer(w, name)
    r = leave(w, invoice(w, c, row("Work", "1000.00"), date="2026-04-15"))
    settle(w, "PAYMENT", {"customer": c["id"], "day": "2026-05-10", "account": money(w), "amount": "565.00", "shares": given((r, "565.00"))})
    return c, r, {"invoice": r["id"], "day": "2026-06-30"}


# 16.41, first company
def test_a_write_off_with_the_conditions_of_the_cra_takes_the_tax_back_in_the_next_return(pay):
    w = company(pay, "STK")
    c, a, v = half_paid(w, "Forty-one Works Ltd.")
    b = leave(w, invoice(w, c, row("Work", "200.00"), date="2026-04-20"))
    f = form(w, "WRITE_OFF", invoice=a["id"], values={"day": "2026-06-30"})
    assert (f["ask"], f["figures"]["possible"], f["figures"]["amount"], says(f["faults"])) == ("QUESTIONS", "65.00", "565.00", {"reported": "Answer the three questions first.", "why": WHY})
    x = tell(w, "WRITE_OFF", {**v, **OFF}, seen="CAD 1,130.00")
    assert (x["code"], x["next"]) == ("E-SALE-CHANGED", "CAD 565.00")
    r = settle(w, "WRITE_OFF", {**v, **OFF}, seen="CAD 565.00")
    assert (r["amount"], r["hst"], r["hst_day"], r["cost"], r["why"]) == ("565.00", "65.00", "2026-06-30", "500.00", "The customer is bankrupt")
    assert entry(w, r["entry_no"]) == [("Bad debts", 50000, 0, None), ("HST", 6500, 0, "BAD_DEBT"), ("Customers owe us", 0, 56500, None)]
    s = seen(w, a)["record"]
    assert (s["state"], s["open"], s["written_off"]) == ("WRITTEN_OFF", "0.00", "565.00")
    g = web(w, "gst_prepare", period_end="2026-06-30")
    assert lines(g, "101", "103", "104", "107", "109") == (120000, 15600, 0, 6500, 9100)  # 1,000.00 and 200.00 with 13 percent; 65.00 come back
    q2 = next(x for x in web(w, "gst_list", details=True)["periods"] if x["to"] == "2026-06-30")
    assert [(x["id"], x["what"], x["number"], x["tax"]) for x in q2["result"]["bad_debts"]] == [(r["id"], "OFF", a["number"], 6500)]
    web(w, "gst_record", entries=[{"kind": "FILED", "period_end": "2026-06-30", "day": "2026-07-08"}])
    x = do(w, r, "VOID", version_no=1, reason="Too early")
    assert (x["code"], x["day"]) == ("E-SETTLE-FILED", "2026-06-30")
    # written off on a day of a return that was filed: the cost stands on that day, the tax in the next return
    n = settle(w, "WRITE_OFF", {"invoice": b["id"], "day": "2026-06-30", **OFF}, seen="CAD 226.00")
    assert (n["hst"], n["hst_day"]) == ("26.00", "2026-07-01")
    # it is paid after all: cost and tax come back
    p = settle(w, "PAYMENT", {"customer": c["id"], "day": "2026-07-05", "account": money(w), "amount": "565.00", "shares": given((a, "565.00"))})
    assert ([(z["amount"], z["back"]) for z in p["shares"]], entry(w, p["entry_no"])) == ([("565.00", True)], [("Chequing", 56500, 0, None), ("Bad debts", 0, 50000, None), ("HST", 0, 6500, "BAD_DEBT")])
    assert (stand(w, a), balance(w, "Bad debts"), balance(w, "Customers owe us")) == (("PAID", "0.00"), 20000, 0)
    g = web(w, "gst_prepare", period_end="2026-09-30")
    assert lines(g, "103", "104", "107") == (0, 6500, 2600)
    x = do(w, r, "VOID", version_no=1, reason="It was paid")
    assert (x["code"], x["number"]) == ("E-SETTLE-LATER", a["number"])
    k = web(w, "customer_statement", customer=c["id"], view="PERIOD")
    assert [(y["kind"], y["amount"]) for y in k["rows"]] == [("INVOICE", "1,130.00"), ("INVOICE", "226.00"), ("RECEIVED", "-565.00"), ("WRITTEN_OFF", "-565.00"), ("WRITTEN_OFF", "-226.00"), ("BACK", "565.00"), ("RECEIVED", "-565.00")] and k["closing"] == "0.00"


# 16.41, second company
def test_a_write_off_without_a_confirmed_condition_is_a_cost_and_no_tax_comes_back(pay):
    w = company(pay, "STL")
    c, a, v = half_paid(w, "Forty-one Mills Ltd.")
    r = settle(w, "WRITE_OFF", {**v, **OFF, "arms_length": "NO"}, seen="CAD 565.00")
    assert (r["cost"], r.get("hst"), entry(w, r["entry_no"])) == ("565.00", None, [("Bad debts", 56500, 0, None), ("Customers owe us", 0, 56500, None)])
    assert lines(web(w, "gst_prepare", period_end="2026-06-30"), "103", "107", "109") == (13000, 0, 13000)
    p = settle(w, "PAYMENT", {"customer": c["id"], "day": "2026-07-05", "account": money(w), "amount": "565.00", "shares": given((a, "565.00"))})
    assert (entry(w, p["entry_no"]), stand(w, a), balance(w, "Bad debts")) == ([("Chequing", 56500, 0, None), ("Bad debts", 0, 56500, None)], ("PAID", "0.00"), 0)
    # taken out again, first the payment and then the write-off: the invoice is open as before
    did(do(w, p, "VOID", version_no=1, reason="It bounced"))
    assert stand(w, a) == ("WRITTEN_OFF", "0.00")
    did(do(w, r, "VOID", version_no=1, reason="They will pay"))
    assert (stand(w, a), balance(w, "Bad debts"), balance(w, "Customers owe us")) == (("OVERDUE", "565.00"), 0, 56500)
    # under the Quick Method the return has no line for it, so nothing is asked
    web(w, "gst_method_set", **QUICK)
    f = form(w, "WRITE_OFF", invoice=a["id"], values={"day": "2026-06-30", "why": "The customer is bankrupt"})
    assert (f["figures"]["gst_method"], f.get("ask"), f["figures"].get("possible"), f["faults"], f["figures"]["cost"]) == ("QUICK", None, None, [], "565.00")


# ---------------------------------------------------------------- 6. every field (F-496 to F-499)
def test_every_field_of_a_payment_says_what_is_wrong(pay):
    c, other = customer(pay, "Field Works Ltd."), customer(pay, "Field Mills Ltd.")
    a = leave(pay, invoice(pay, c, row("Work", "100.00"), date="2026-06-01"))
    good = {"customer": c["id"], "day": "2026-06-20", "account": money(pay), "amount": "113.00", "shares": given((a, "113.00"))}
    free = {**good, "shares": [], "deposit": "YES"}
    for change, want in (
            ({**free, "customer": ""}, {"customer": "Choose a customer."}), ({**free, "customer": str(uuid.uuid4())}, {"customer": "Choose a customer."}), ({**free, "day": ""}, {"day": "Enter the day."}),
            ({**free, "day": "20 June"}, {"day": "Enter a day in the form 2026-07-15."}), ({**free, "day": "2026-07-11"}, {"day": "A payment cannot be in the future."}),
            ({**free, "day": "2025-12-31"}, {"day": "The books of 2025 are not kept here. Choose a day from 2026-01-01."}), ({**free, "account": ""}, {"account": "Choose the account of the money."}),
            ({**free, "account": c["id"]}, {"account": "Choose the account that received the money."}), ({**free, "amount": ""}, {"amount": "Enter an amount above 0.00."}), ({**free, "amount": "0.00"}, {"amount": "Enter an amount above 0.00."}),
            ({**free, "amount": "-5"}, {"amount": "Enter an amount from 0.00 to 999,999,999.99."}), ({**free, "amount": "1.234"}, {"amount": "An amount in CAD has at most 2 decimals."}), ({**free, "method": "BARTER"}, {"method": "Choose an entry of the list."}),
            ({**free, "note": "x" * 401}, {"note": "At most 400 characters; 401 were typed."}), ({**free, "deposit": "PERHAPS"}, {"deposit": "Choose yes or no."}),
            ({**good, "shares": "all"}, {"shares": "A list is expected."}), ({**good, "shares": given((a, "ten"))}, {f"share.{a['id']}": "Enter an amount above 0.00."}),
            ({**good, "shares": given((a, "50.00"), (a, "63.00"))}, {f"share.{a['id']}": "This invoice stands twice in the list."}), ({**good, "customer": other["id"]}, {"shares": ANEW}),
            ({**good, "day": "2026-05-31"}, {f"share.{a['id']}": "This invoice is of 2026-06-01, after the day of the payment."})):
        assert faults(tell(pay, "PAYMENT", change)) == want, change
    # the start: nothing typed yet
    assert faults(tell(pay, "PAYMENT", {})) == {"customer": "Choose a customer.", "day": "Enter the day.", "account": "Choose the account of the money.", "amount": "Enter an amount above 0.00."}
    for kind, change, want in (
            ("CREDIT_USE", {"customer": other["id"], "day": "2026-07-01"}, {"shares": "Enter how much of the credit goes to which invoice."}),
            ("REFUND", {"customer": other["id"], "day": "2026-07-01", "account": money(pay), "amount": "5.00"}, {"amount": "On this day only 0.00 of the credit is there."}),
            ("WRITE_OFF", {}, {"invoice": "Choose the invoice.", "day": "Enter the day.", "why": WHY}),
            ("WRITE_OFF", {"invoice": a["id"], "day": "2026-05-31", **OFF}, {"day": "The invoice is of 2026-06-01."}),
            ("WRITE_OFF", {"invoice": a["id"], "day": "2026-07-11", **OFF}, {"day": "A write-off cannot be in the future."}),
            ("WRITE_OFF", {"invoice": str(uuid.uuid4()), "day": "2026-07-01", **OFF}, {"invoice": "This invoice is not open."})):
        assert faults(tell(pay, kind, change)) == want, (kind, change)
    r = tell(pay, "PAYMENT", {**good, "amont": "1.00"})
    assert (r["code"], r["field"]) == ("E-INPUT", "amont") and "amount" in r["allowed"], r
    assert (tell(pay, "GIFT", good)["code"], call(pay, "settle_do", action="RECORD", kind="PAYMENT", values=good)["code"], call(pay, "settle_do", action="FORGET")["code"]) == ("E-INPUT", "E-INPUT", "E-INPUT")
    lock(pay, "2026-01-01", "2026-12-31")
    try:
        assert faults(tell(pay, "PAYMENT", free)) == {"day": "The year 2026 is closed."}
    finally:
        lock(pay, "2026-01-01", "2026-12-31", "UNLOCK")
    assert stand(pay, a) == ("OVERDUE", "113.00")  # nothing of all this was recorded


def test_the_list_is_found_by_state_customer_and_words(pay):
    c = customer(pay, "Listed Works Ltd.")
    a = leave(pay, invoice(pay, c, row("Work", "100.00"), date="2026-06-01"))
    v = {"customer": c["id"], "account": money(pay), "amount": "113.00"}
    r = settle(pay, "PAYMENT", {**v, "day": "2026-06-20", "shares": given((a, "113.00")), "note": "Paid at the counter"})
    x = settle(pay, "PAYMENT", {**v, "day": "2026-06-21"})
    did(do(pay, x, "VOID", version_no=1, reason="Entered twice"))
    ls = lambda **p: [y["id"] for y in web(pay, "settle_list", customer=c["id"], **p)["rows"]]
    assert (ls(), ls(state="PAYMENT"), ls(state="UNPROVED"), ls(state="VOID"), ls(state="REFUND")) == ([r["id"]], [r["id"]], [r["id"]], [x["id"]], [])
    assert (ls(q="listed"), ls(q=a["number"]), ls(q="nobody")) == ([r["id"]], [r["id"]], [])
    s = web(pay, "settle_list", customer=c["id"])
    assert (s["customer"], s["count"], s["states"]["VOID"], s["own_books"], s["may"]) == ({"id": c["id"], "name": c["name"]}, 1, 1, True, True)
    assert call(pay, "settle_list", state="PENDING")["code"] == "E-INPUT" and call(pay, "settle_list", id=str(uuid.uuid4()))["code"] == "E-NOT-FOUND"


# ---------------------------------------------------------------- 7. who may do what (section 16 of the design)
def test_no_ai_records_a_payment_and_books_in_wave_take_none(pay):
    c = customer(pay, "Nobody Works Ltd.")
    v = {"customer": c["id"], "day": "2026-06-20", "account": money(pay), "amount": "5.00"}
    before = count(pay, "tfai_payment")
    r = pay["inst"].call(pay["bk"].owner, "settle_do", company_id=pay["bk"].cid, action="RECORD", kind="PAYMENT", new_id=str(uuid.uuid4()), values=v)
    assert r["code"] == "E-USER-ACTION-REQUIRED" and count(pay, "tfai_payment") == before, r
    # it may read what there is
    r = pay["inst"].call(pay["bk"].owner, "settle_list", company_id=pay["bk"].cid)
    assert r["ok"] and r["view"] == "LIST", r
    w = {"inst": pay["inst"], "bk": Books(pay["inst"], "STM")}
    x = call(w, "settle_do", action="RECORD", kind="PAYMENT", new_id=str(uuid.uuid4()), values=v)
    s = web(w, "settle_list")
    assert (x["code"], x["reason"], s["own_books"], s["rows"]) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS", False, [])


def test_a_user_of_a_cpa_records_payments_but_neither_refunds_nor_writes_off(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "stp")
    inst = w["inst"]
    c = by(w, "uma", "catalog_set", "K1", kind="CUSTOMER", values={"name": "Maple Stone Ltd.", **{k: v for k, v in HOME.items() if k != "taxes"}, "email": "maple@synthetic.invalid"})
    assert c["ok"], c
    v = {"customer": c["record"]["id"], "day": "2026-06-01", "amount": "50.00"}
    told = lambda who, co, kind, values, **p: by(w, who, "settle_do", co, action="RECORD", kind=kind, new_id=str(uuid.uuid4()), values=values, **p)
    assert told("uma", "K1", "PAYMENT", v)["code"] == "E-BOOK-SOURCE"
    year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w["K1"]])[0][0]
    assert inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["K1"], me(w, "ada")["id"], year])[0][0]["outcome"] == "RECORDED"
    cash = inst.sql("SELECT id::text FROM tfai_chart_account WHERE company_id = %s AND special = 'CASH'", [w["K1"]])[0][0]
    v["account"] = cash
    r = told("uma", "K1", "PAYMENT", v)
    assert r["ok"] and r["record"]["rest"] == "50.00", r
    a, b = (by(w, who, "settle_list", "K1", id=r["record"]["id"]) for who in ("uma", "ada"))
    assert (a["may"], b["may"]) == (False, True)
    assert told("uma", "K1", "REFUND", v)["code"] == "E-AUTH-ROLE" and told("uma", "K1", "WRITE_OFF", {"why": "No money"}, seen="CAD 1.00")["code"] == "E-AUTH-ROLE"
    a, b = (by(w, who, "customer_statement", "K1", customer=v["customer"]) for who in ("uma", "ada"))
    assert ("mail" in a, b["mail"]["to"], a["closing"], b["credit"]) == (False, "maple@synthetic.invalid", "-50.00", "50.00")
    f = told("ada", "K1", "REFUND", v)
    assert f["ok"] and by(w, "uma", "settle_do", "K1", id=f["record"]["id"], action="VOID", version_no=1, reason="I want it back")["code"] == "E-AUTH-ROLE"
    for who, co in (("uri", "K1"), ("uma", "K2")):
        for tool, p in (("settle_list", {}), ("settle_do", {"id": r["record"]["id"], "action": "VOID", "reason": "Not mine"}), ("customer_statement", {"customer": v["customer"]})):
            assert by(w, who, tool, co, **p)["code"] == "E-NOT-FOUND", (who, tool)
    assert by(w, "ada", "settle_list", "K2", id=r["record"]["id"])["code"] == "E-NOT-FOUND" and by(w, "ada", "customer_statement", "K2", customer=v["customer"])["code"] == "E-NOT-FOUND"
