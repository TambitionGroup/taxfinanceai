# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: bills of suppliers and invoices of customers that come as a file, their entry in the own books, bills whose paper will follow, credit notes of
suppliers, what is to be paid, and the bank lines and payments that settle them (banking 0068: bill_run.sql, with settle_run.sql and settle_act.sql for the side of the
suppliers; R-262, and the part of R-265 and R-266 that belongs to a bill; criteria 16.43 to 16.47 and, in own books, 16.55 to 16.57, 16.61, 16.62 and 16.65; field rules
F-500, F-507, F-519 and F-520). The pages have their tests in worker/test/bill.test.mjs. Every name, number and amount is made up; every expected value is worked out
here by hand."""
import uuid
from concurrent.futures import ThreadPoolExecutor

import pytest

from .b19_world import Books
from .platform_world import platform
from .test_invoice_review import ai, press, pressed_no
from .test_ledger_book import bank, cr, dr, lock, post
from .test_match_invoices import confirm as pressed
from .test_match_invoices import left, lst, pick, rows
from .test_rights import by, me
from .test_sale_papers import NOW, count, own_year
from .test_settle_papers import balance, company, confirm, last, line, money, offers, settle, tell
from .test_trade_records import add, call, faults
from .test_wp02_intake import at
from .test_wp11_calendar import step
from .test_wp13_invoices import GST, buy, sell, web
from .test_wp15_registers import made, put
from .test_wp18_gst import lines as boxes

OWED, AHEAD, WAIT = "We owe suppliers", "Supplier credits and money paid ahead", "To be clarified"
WHY = "Enter the reason, at least 3 characters."


@pytest.fixture(scope="module")
def bil(tmp_path_factory, bootstrapped):
    """A company registered for the GST/HST whose books of 2026 are kept here, without any bank statement; the books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "bil", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    w["name"] = "CO-INV Synthetic"
    return w


def firm(bil, name):
    """One more company with the same settings: a list, its sums and the bank lines hold for the whole company, so a test that counts them has its own."""
    n = company(bil, name)
    n["name"] = f"CO-{name} Synthetic"
    return n


def read(w, party, total, day, number, account="Office", tax=None, net=None, **kw):
    """The invoice of a supplier, read and looked at by the AI: (file, reading)."""
    src, rid = buy(w, party, total, day, kind="BILL", confirm=False, number=number, subtotal=net, tax=tax, **{"buyer": w["name"], "gst": GST if tax else None, **kw})
    ai(w, rid, account=account)
    return src, rid


def booked(w, party, total, day, number, account="Office", **kw):
    """The same, accepted by a person: (file, what the press says about its bill)."""
    src, _ = read(w, party, total, day, number, account, **kw)
    b = press(w, src)["bill"]
    assert b["outcome"] == "RECORDED", b
    return src, b


def acc(w, name):
    return w["inst"].sql("SELECT id::text FROM tfai_chart_account WHERE company_id = %s AND name = %s AND state = 'ACTIVE'", [w["bk"].cid, name])[0][0]


def shown(w, b):
    return web(w, "bill_list", id=b["id"])


def record(w, b):
    return shown(w, b)["record"]


def stand(w, b):
    x = record(w, b)
    return x["state"], x.get("open")


def form(w, **p):
    return web(w, "bill_list", view="FORM", **p)


def hand(w, supplier, amount, day, account="Office", **values):
    """A bill whose paper will follow, as the page sends it; the raw answer."""
    return call(w, "bill_do", action="RECORD", new_id=str(uuid.uuid4()), values={"supplier": supplier["id"], "day": day, "amount": amount, **({"account": acc(w, account)} if account else {}), **values})


def owed(w, *p, **values):
    r = hand(w, *p, **values)
    assert r.get("outcome") == "RECORDED", r
    return r["record"]


def do(w, b, action, **p):
    return call(w, "bill_do", id=b["id"], action=action, **p)


def did(r):
    assert r.get("outcome") == "RECORDED", r
    return r["record"]


def share(b, amount):
    return [{"invoice": b["id"], "amount": amount}]


def kinds(w):
    """What stands in the books: the kind of every entry that counts, in the order of their numbers."""
    return [k for k, in w["inst"].sql("SELECT e.kind FROM tfai_entry e WHERE e.company_id = %s AND e.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM tfai_entry x WHERE x.company_id = e.company_id "
                                      "AND x.entry_no = e.entry_no AND x.version_no > e.version_no) ORDER BY e.entry_no", [w["bk"].cid])]


def register(w, kind):
    return [c for c, in w["inst"].sql("SELECT content FROM tfai_register_now(%s, %s)", [w["bk"].cid, kind])]


def booked_lines(w, b):
    return last(w, b["entry_no"])[2]


# ---------------------------------------------------------------- 1. an accepted invoice stands in the books (R-262, R-265)
# 16.55
def test_an_accepted_invoice_is_booked_in_the_same_step_and_only_once(bil):
    src, _ = read(bil, "Cedar Paper Co.", "226.00", "2026-06-20", "CP-1", net="200.00", tax="26.00", due_date="2026-07-20")
    before = count(bil, "tfai_entry")
    f = form(bil, source=src)
    assert (f["state"], f["why"], f["paper"], "id" in f) == ("OUT", "REVIEW", True, False) and count(bil, "tfai_entry") == before  # what the AI says books nothing
    a = press(bil, src)["bill"]
    assert (a["outcome"], a["number"], a["kind"], "joined" in a) == ("RECORDED", "CP-1", "BILL", False)
    assert last(bil, a["entry_no"]) == (1, "POSTED", [("Office", 20000, 0, None), ("HST", 2600, 0, "ITC"), (OWED, 0, 22600, None)])
    s = shown(bil, a)
    r = s["record"]
    assert (r["side"], r["kind"], r["state"], r["customer"], r["date"], r["end"], r["origin"], r["source_id"]) == ("EXPENSE", "BILL", "OPEN", "Cedar Paper Co.", "2026-06-20", "2026-07-20", "PAPER", src)
    assert (r["total"], r["net"], r["gst"], r["hst"], r["open"], r["account"]["name"], r["lines_all"]) == ("226.00", "200.00", "26.00", "26.00", "226.00", "Office", 1)
    assert not {"missing", "hst_waits", "joined", "payer", "paid"} & set(r)
    assert s["entry"]["day"] == "2026-06-20" and [(x["account"], x.get("debit"), x.get("credit")) for x in s["entry"]["lines"]] == [("Office", "200.00", None), ("HST", "26.00", None), (OWED, None, "226.00")]
    assert s["originals"][src]["file_id"] and web(bil, "catalog_list", kind="SUPPLIER", id=r["customer_id"])["record"]["name"] == "Cedar Paper Co."
    assert bil["inst"].sql("SELECT event, source_kind, source_id FROM tfai_entry_source WHERE company_id = %s AND entry_no = %s", [bil["bk"].cid, a["entry_no"]]) == [("BILL", "SOURCE_FILE", src)]
    assert bil["inst"].sql("SELECT kind, origin, description FROM tfai_entry WHERE company_id = %s AND entry_no = %s", [bil["bk"].cid, a["entry_no"]]) == [("BILL", "PROGRAM", "Bill CP-1 of Cedar Paper Co.")]
    # a second press changes nothing
    again = press(bil, src)
    assert (again["outcome"], "bill" in again, count(bil, "tfai_entry")) == ("UNCHANGED", False, before + 1)
    # another account takes a reason and makes a new version of the same entry
    assert pressed_no(bil, src, account="Repairs")["code"].startswith("E-") and stand(bil, a) == ("OPEN", "226.00")
    n = press(bil, src, account="Repairs", reason="It was for the printer")["bill"]
    assert (n["id"], n["entry_no"]) == (a["id"], a["entry_no"]) and last(bil, a["entry_no"]) == (2, "POSTED", [("Repairs", 20000, 0, None), ("HST", 2600, 0, "ITC"), (OWED, 0, 22600, None)])
    # refused after all: it leaves the books, and accepted again it stands there under the same number
    n = press(bil, src, "REJECTED", note="It was sent twice")["bill"]
    assert (n["outcome"], n["back"], n["why"], n["id"]) == ("RECORDED", True, "REVIEW", a["id"])
    assert last(bil, a["entry_no"])[:2] == (3, "VOID") and stand(bil, a) == ("VOID", None)
    n = press(bil, src, reason="It is another delivery")["bill"]
    assert (n["id"], n["entry_no"], last(bil, a["entry_no"])[:2], stand(bil, a)) == (a["id"], a["entry_no"], (4, "POSTED"), ("OPEN", "226.00"))
    assert [(h["version_no"], h["state"], h.get("reason")) for h in shown(bil, a)["history"]] == [(4, "POSTED", "It is another delivery"), (3, "VOID", "It was sent twice"), (2, "POSTED", "It was for the printer"), (1, "POSTED", None)]
    assert count(bil, "tfai_entry") == before + 4


def test_the_invoice_of_a_customer_that_comes_as_a_file_is_income_and_is_paid_like_every_other(bil):
    src, rid = sell(bil, "Fir Lodge Ltd.", "113.00", "2026-06-15", "F-501", tax="13.00", subtotal="100.00", confirm=False)
    ai(bil, rid, account="Sales and services")
    a = press(bil, src)["bill"]
    assert booked_lines(bil, a) == [("Sales and services", 0, 10000, None), ("HST", 0, 1300, "HST"), ("Customers owe us", 11300, 0, None)]
    r = record(bil, a)
    assert (r["side"], r["kind"], r["open"], r["customer"]) == ("INCOME", "BILL", "113.00", "Fir Lodge Ltd.")
    assert a["id"] in [x["id"] for x in web(bil, "bill_list", side="INCOME")["rows"]] and a["id"] not in [x["id"] for x in web(bil, "bill_list")["rows"]]
    # on the statement of account it is marked as a file, so that its link leads to this record
    x = web(bil, "customer_statement", customer=r["customer_id"])
    assert ([(y["id"], y["open"]) for y in x["rows"]], x["files"]) == ([(a["id"], "113.00")], [a["id"]])
    p = settle(bil, "PAYMENT", {"customer": r["customer_id"], "day": "2026-07-01", "account": money(bil), "amount": "113.00", "shares": share(a, "113.00")})
    assert booked_lines(bil, p) == [("Chequing", 11300, 0, None), ("Customers owe us", 0, 11300, None)] and stand(bil, a) == ("PAID", "0.00")
    s = shown(bil, a)["settled"]["rows"]
    assert [(x["kind"], x["no"], x["share"]) for x in s] == [("PAYMENT", p["no"], "113.00")]


# 16.57, the part without a bank line
def test_a_cost_that_somebody_else_paid_is_owed_to_that_person_and_not_to_the_supplier(bil):
    src, a = booked(bil, "Lakeside Stationers", "56.50", "2026-06-05", "LS-5", net="50.00", tax="6.50", paid_by="OWNER")
    assert booked_lines(bil, a) == [("Office", 5000, 0, None), ("HST", 650, 0, "ITC"), ("Company owes the owner", 0, 5650, None)]
    r = record(bil, a)
    assert (r["state"], r["paid_on"], r["payer"]["what"], r["payer"]["name"], "open" in r) == ("PAID", "2026-06-05", "PERSON", "The owner", False)
    # a person knows better: the cash register, then nobody yet
    assert faults(do(bil, a, "CHANGE", version_no=1, values={"payer": "CASH"})) == {"reason": WHY}
    did(do(bil, a, "CHANGE", version_no=1, values={"payer": "CASH"}, reason="From the till"))
    assert booked_lines(bil, a)[-1] == ("Cash", 0, 5650, None) and record(bil, a)["payer"] == {"what": "CASH"}
    r = did(do(bil, a, "CHANGE", version_no=2, values={"payer": "OPEN"}, reason="Nobody paid yet"))
    assert booked_lines(bil, a)[-1] == (OWED, 0, 5650, None) and (r["open"], "payer" in r, r["version_no"]) == ("56.50", False, 3)
    # the answer holds although the paper says that the owner paid
    n = press(bil, src, account="Computer costs", reason="Toner for the printer")["bill"]
    assert n["outcome"] == "RECORDED" and booked_lines(bil, a) == [("Computer costs", 5000, 0, None), ("HST", 650, 0, "ITC"), (OWED, 0, 5650, None)]
    assert do(bil, a, "CHANGE", version_no=2, values={"payer": "CASH"}, reason="Too late")["code"] == "E-STATE-TRANSITION"


def test_only_the_part_of_the_company_is_cost_and_only_a_complete_paper_gives_the_tax_back(bil):
    # 40 percent of 113.00 are the company's: 40.00 cost and 5.20 HST; the other 67.80 the owner owes
    src, a = booked(bil, "Mixed Goods Co.", "113.00", "2026-06-08", "MG-1", net="100.00", tax="13.00")
    doc = bil["inst"].sql("SELECT id::text FROM tfai_supplier_document WHERE company_id = %s AND source_id = %s ORDER BY seq DESC LIMIT 1", [bil["bk"].cid, src])[0][0]
    web(bil, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    web(bil, "invoice_answer", fiscal_year=2026, side="EXPENSE", answers=[{"subject": "DOC:" + doc, "question": "COST", "answer": "MIXED", "percent": "40", "reason": "Partly for the household"}])
    assert booked_lines(bil, a) == [("Office", 4000, 0, None), ("HST", 520, 0, "ITC"), ("Company owes the owner", 6780, 0, None), (OWED, 0, 11300, None)]
    assert (record(bil, a)["owner"], stand(bil, a)) == ("67.80", ("OPEN", "113.00"))
    # tax of 13.00 or more on a paper that does not name the supplier's number: all of it is cost
    w = firm(bil, "BNP")
    _, b = booked(w, "Nameless Tools", "226.00", "2026-06-09", "NT-1", net="200.00", tax="26.00", gst=None)
    assert booked_lines(w, b) == [("Office", 22600, 0, None), (OWED, 0, 22600, None)] and (record(w, b)["gst"], "hst" in record(w, b)) == ("26.00", False)
    # it needs no entry of its own: it leaves the books
    doc = w["inst"].sql("SELECT id::text FROM tfai_supplier_document WHERE company_id = %s AND number_key = 'NT1'", [w["bk"].cid])[0][0]
    w["inst"].dok(w["bk"].owner, "supplier_document_classify", company_id=w["bk"].cid, document_id=doc, **{"class": "NO_POSTING_REQUIRED"}, reason="A copy for our files")
    assert (last(w, b["entry_no"])[1], stand(w, b)) == ("VOID", ("VOID", None))


def test_a_bill_in_another_currency_is_booked_at_the_rate_of_its_day_and_keeps_it(bil):
    bil["inst"].bank_rates(("USD", "2026-06-10", "1.37"))
    _, a = booked(bil, "Nevada Fonts Inc.", "100.00", "2026-06-10", "NF-1", currency="USD")
    assert booked_lines(bil, a) == [("Office", 13700, 0, None), (OWED, 0, 13700, None)]
    r = record(bil, a)
    assert (r["currency"], r["total"], r["open"], r["cad"], float(r["rate"])) == ("USD", "100.00", "100.00", "137.00", 1.37)
    assert bil["inst"].sql("SELECT l.foreign_minor, l.currency, l.rate FROM tfai_entry e JOIN tfai_entry_line l ON l.entry_id = e.id WHERE e.company_id = %s AND e.entry_no = %s ORDER BY l.line_no DESC LIMIT 1", [bil["bk"].cid, a["entry_no"]])[0][:2] == (10000, "USD")


def test_a_paper_of_a_year_that_is_kept_elsewhere_stays_out_of_the_books(bil):
    src, _ = read(bil, "Elder Archive Co.", "45.00", "2025-06-05", "EA-1")
    before = count(bil, "tfai_entry")
    assert press(bil, src, reason="A paper of last year")["bill"] == {"outcome": "OUT", "why": "BOOKS"}
    f = form(bil, source=src)
    assert (f["state"], f["why"], count(bil, "tfai_entry")) == ("OUT", "BOOKS", before)
    x = call(bil, "bill_do", action="BOOK", source=src)
    assert (x["code"], x["reason"]) == ("E-BILL-STATE", "BOOKS")


# 16.43
def test_a_bill_is_divided_into_lines_that_add_up_to_the_paper(bil):
    _, a = booked(bil, "Tamarack Supply", "339.00", "2026-06-11", "TS-33", net="300.00", tax="39.00")
    three = [{"account": acc(bil, "Office"), "amount": "150.00", "tag": "Shop", "note": "Paper"}, {"account": acc(bil, "Repairs"), "amount": "100.00"}, {"account": acc(bil, "Advertising"), "amount": "50.00"}]
    bad = [*three[:2], {**three[2], "amount": "41.00"}]
    says = "The lines add up to 291.00, the bill without GST/HST is 300.00. The difference is 9.00."
    f = form(bil, id=a["id"], values={"lines": bad})
    assert (f["state"], f["left"], {x["field"]: x["says"] for x in f["faults"]}) == ("FAULT", "9.00", {"lines": says})
    assert faults(do(bil, a, "CHANGE", version_no=1, values={"lines": bad}, reason="Three purposes")) == {"lines": says} and last(bil, a["entry_no"])[0] == 1
    r = did(do(bil, a, "CHANGE", version_no=1, values={"lines": three}, reason="Three purposes"))
    assert booked_lines(bil, a) == [("Office", 15000, 0, None), ("Repairs", 10000, 0, None), ("Advertising", 5000, 0, None), ("HST", 3900, 0, "ITC"), (OWED, 0, 33900, None)]
    s = shown(bil, a)["record"]
    assert (r["lines_all"], s["lines_by"], [(x["account_name"], x["amount"], x["money"], x.get("tag")) for x in s["lines"]]) == (3, "PERSON", [("Office", "150.00", "150.00", "Shop"), ("Repairs", "100.00", "100.00", None), ("Advertising", "50.00", "50.00", None)])
    assert do(bil, a, "CHANGE", version_no=2, values={"lines": three}, reason="Again")["outcome"] == "UNCHANGED"
    # one line takes the rest, one lowers the bill, and a line without HST carries its price alone
    more = [{"account": acc(bil, "Office"), "amount": ""}, {"account": acc(bil, "Repairs"), "amount": "110.00"}, {"account": acc(bil, "Advertising"), "amount": "-10.00"}]
    did(do(bil, a, "CHANGE", version_no=2, values={"lines": more}, reason="A discount"))
    assert booked_lines(bil, a) == [("Office", 20000, 0, None), ("Repairs", 11000, 0, None), ("Advertising", 0, 1000, None), ("HST", 3900, 0, "ITC"), (OWED, 0, 33900, None)]
    # back to one line on the account of the review
    did(do(bil, a, "CHANGE", version_no=3, values={"auto": "YES"}, reason="One purpose after all"))
    assert booked_lines(bil, a)[0] == ("Office", 30000, 0, None) and "lines_by" not in shown(bil, a)["record"]


# ---------------------------------------------------------------- 2. things that are used for years, and costs of several months (R-262, R-266)
# 16.46
def test_a_computer_is_accepted_only_with_its_class_and_its_first_day_of_use(bil):
    src, _ = read(bil, "Quarry Computers", "2260.00", "2026-06-12", "QC-9", "Computers", net="2000.00", tax="260.00", due_date="2026-07-12", lines=[("Laptop computer", "2000.00")])
    before = count(bil, "tfai_entry")
    x = pressed_no(bil, src)
    assert (x["code"], x["account"], [(y["line"], y["category"], y["class"], y["needs_class"], y["amount"]) for y in x["lines"]]) == ("E-BILL-ASSET", "Computers", [(1, "COMPUTER", "50", True, "2,000.00")])
    # neither the decision nor an entry nor a line of the register is stored
    assert (form(bil, source=src)["why"], count(bil, "tfai_entry"), register(bil, "ASSET")) == ("REVIEW", before, [])
    assert pressed_no(bil, src, asset={"class": "50"})["code"] == "E-BILL-ASSET" and pressed_no(bil, src, asset={"class": "fifty", "in_service": "2026-06-15"})["code"] == "E-FIELDS"
    x = pressed_no(bil, src, asset={"klass": "50"})
    assert (x["code"], x["field"]) == ("E-INPUT", "asset")
    a = press(bil, src, asset={"class": "50", "in_service": "2026-06-15", "name": "Laptop of the shop"})["bill"]
    assert booked_lines(bil, a) == [("Computers", 200000, 0, None), ("HST", 26000, 0, "ITC"), (OWED, 0, 226000, None)]
    c, = register(bil, "ASSET")
    assert (c["name"], c["category"], c["cost"], c["acquired"], c["in_service"], c["tax_class"], c["supplier"], c["account"], c["how"]) == ("Laptop of the shop", "COMPUTER", 200000, "2026-06-12", "2026-06-15", "50", "Quarry Computers", "Computers", "PURCHASE")
    i, = shown(bil, a)["items"]
    assert (i["line"], i["kind"], i["name"], i["class"], i["in_service"]) == (1, "ASSET", "Laptop of the shop", "50", "2026-06-15")
    # the same item of the register follows the bill, and goes when the bill goes
    did(do(bil, a, "CHANGE", version_no=1, values={"lines": [{"account": acc(bil, "Computers"), "amount": "2000.00", "class": "50", "in_service": "2026-06-20", "name": "Laptop of the shop"}]}, reason="Used from the 20th"))
    j, = shown(bil, a)["items"]
    assert (j["item_id"], j["in_service"], [y["in_service"] for y in register(bil, "ASSET")]) == (i["item_id"], "2026-06-20", ["2026-06-20"])
    press(bil, src, "REPLACE", note="Ask for a corrected one")
    assert register(bil, "ASSET") == [] and stand(bil, a) == ("VOID", None)


def test_a_list_accepts_the_invoice_and_its_entry_waits_for_the_answer(bil):
    w = firm(bil, "BLA")
    (one, r1), (two, r2) = read(w, "Quarry Desks", "1130.00", "2026-06-12", "QD-1", "Furniture", net="1000.00", tax="130.00", due_date="2026-07-12", lines=[("Office furniture", "1000.00")]), read(w, "Cedar Paper Co.", "20.00", "2026-06-13", "CP-2")
    # the desk is a matter of its own in the list (asset or expense?), the paper is not
    a, b = web(w, "invoice_mark", invoices=[{"source_id": one, "record_id": r1}], mark="ACCEPTED", finding="ASSET_OR_EXPENSE"), web(w, "invoice_mark", invoices=[{"source_id": two, "record_id": r2}], mark="ACCEPTED")
    assert (a["accepted"], a["left"], b["accepted"], b["left"], kinds(w)) == (1, [], 1, [], ["BILL"])
    waits = web(w, "bill_list", view="WAITS")
    assert (waits["count"], waits["ready"], [(x["source_id"], x["state"], x["why"], x["customer"], x["total"]) for x in waits["rows"]]) == (1, 0, [(one, "WAIT", "ASSET", "Quarry Desks", "1,130.00")])
    home = lambda: w["inst"].sql("SELECT tfai_home_waits(%s)", [w["bk"].cid])[0][0].get("bills_wait") or 0
    assert (home(), web(w, "bill_list")["sums"]["waits"]) == (1, 1)
    f = form(w, source=one)
    assert (f["state"], f["why"], f["lines"][0]["asks"]["class"]) == ("WAIT", "ASSET", "8")
    asked = {"lines_1_in_service": "Enter the first day of use.", "lines_1_class": "Enter the class, for example 50 for computers."}
    assert faults(call(w, "bill_do", action="BOOK", source=one)) == asked
    assert call(w, "bill_do", action="BOOK")["outcome"] == "UNCHANGED" and home() == 1  # nothing was ready
    line = {"account": acc(w, "Furniture"), "amount": "1000.00", "class": "8"}
    assert faults(call(w, "bill_do", action="BOOK", source=one, values={"lines": [line]})) == {"lines_1_in_service": asked["lines_1_in_service"]}
    b = did(call(w, "bill_do", action="BOOK", source=one, values={"lines": [{**line, "in_service": "2026-06-12"}]}))
    assert booked_lines(w, b) == [("Furniture", 100000, 0, None), ("HST", 13000, 0, "ITC"), (OWED, 0, 113000, None)] and [c["tax_class"] for c in register(w, "ASSET")] == ["8"]
    assert (home(), kinds(w)) == (0, ["BILL", "BILL"])


def test_a_cost_of_several_months_goes_into_the_register_with_its_plan(bil):
    _, a = booked(bil, "Granite Insurance", "1200.00", "2026-06-15", "GI-1", "Insurance", due_date="2026-07-15", lines=[("Insurance of the office", "1200.00")])
    l = {"account": acc(bil, "Insurance"), "amount": "1200.00", "from": "2026-07-01", "to": "2027-06-30"}
    did(do(bil, a, "CHANGE", version_no=1, values={"lines": [l]}, reason="It covers a year"))
    c, = register(bil, "DEFERRAL")
    assert (c["type"], c["party"], c["amount"], c["from"], c["to"], c["booked"], c["account"]) == ("PREPAID", "Granite Insurance", 120000, "2026-07-01", "2027-06-30", "2026-06-15", "Insurance")
    assert booked_lines(bil, a) == [("Insurance", 120000, 0, None), (OWED, 0, 120000, None)]  # the share of the next year is booked with the year-end entries
    assert [(i["kind"], i["from"], i["to"]) for i in shown(bil, a)["items"]] == [("DEFERRAL", "2026-07-01", "2027-06-30")]
    did(do(bil, a, "CHANGE", version_no=2, values={"auto": "YES"}, reason="It covers June only"))
    assert register(bil, "DEFERRAL") == [] and shown(bil, a)["items"] == []


# ---------------------------------------------------------------- 3. bills whose paper will follow (R-262)
# 16.44, first paper
def test_the_paper_of_a_bill_by_hand_joins_it_and_only_then_the_tax_is_claimed(bil):
    w = firm(bil, "BLB")
    s = add(w, "SUPPLIER", "Birch Print Shop", terms="30")
    h = owed(w, s, "226.00", "2026-06-10", tax="26.00", note="Flyers for the summer")
    assert last(w, h["entry_no"]) == (1, "POSTED", [("Office", 20000, 0, None), ("HST", 2600, 0, "ITC_WAITS"), (OWED, 0, 22600, None)])
    assert (h["ref"], h["missing"], h["hst_waits"], h["hst"], h["end"], h["origin"], h["state"], "source_id" in h) == ("B-0001", True, True, "26.00", "2026-07-10", "PERSON", "OPEN", False)
    m = web(w, "bill_list", state="MISSING")
    assert (m["count"], m["sums"]["missing"], [x["id"] for x in m["rows"]]) == (1, 1, [h["id"]])
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    assert boxes(web(w, "gst_prepare", period_end="2026-06-30"), "106") == (0,)
    # the paper of the same supplier and amount, two days later
    src, _ = read(w, "Birch Print Shop", "226.00", "2026-06-12", "BP-77", net="200.00", tax="26.00")
    f = form(w, source=src)
    a = press(w, src)["bill"]
    assert (f["why"], a["outcome"], a["joined"], a["id"], a["entry_no"], a["number"]) == ("REVIEW", "RECORDED", True, h["id"], h["entry_no"], "BP-77")
    assert last(w, h["entry_no"]) == (2, "POSTED", [("Office", 20000, 0, None), ("HST", 2600, 0, "ITC"), (OWED, 0, 22600, None)]) and kinds(w) == ["BILL"]
    r = record(w, h)
    assert (r["joined"], r["source_id"], r["date"], r["hst"], r["reason"], "missing" in r, "hst_waits" in r) == (True, src, "2026-06-12", "26.00", "The paper arrived.", False, False)
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    assert boxes(web(w, "gst_prepare", period_end="2026-06-30"), "106") == (2600,) and web(w, "bill_list")["sums"]["missing"] == 0
    # it was the paper of another bill: both stand by themselves, and the one by hand waits for its paper again
    assert faults(do(w, h, "APART", version_no=2)) == {"reason": WHY}
    did(do(w, h, "APART", version_no=2, reason="It is a second order"))
    x = record(w, h)
    assert (x["missing"], x["hst_waits"], x["date"], last(w, h["entry_no"])[2][1]) == (True, True, "2026-06-10", ("HST", 2600, 0, "ITC_WAITS"))
    every = web(w, "bill_list")
    assert (every["count"], every["sums"]["open"], kinds(w)) == (2, "452.00", ["BILL", "BILL"]) and {y.get("source_id") for y in every["rows"]} == {None, src}


# 16.44, second paper
def test_a_paper_of_another_amount_waits_until_a_person_decides(bil):
    w = firm(bil, "BLC")
    s = add(w, "SUPPLIER", "Birch Print Shop")
    h = owed(w, s, "226.00", "2026-06-10", tax="26.00")
    src, _ = read(w, "Birch Print Shop", "236.00", "2026-06-12", "BP-78", net="208.85", tax="27.15")
    a = press(w, src)["bill"]
    assert a == {"outcome": "WAIT", "why": "JOIN"} and kinds(w) == ["BILL"] and balance(w, OWED) == -22600  # not two bills
    x, = web(w, "bill_list", view="WAITS")["rows"]
    assert (x["why"], x["total"], [(c["id"], c["ref"], c["total"]) for c in x["candidates"]]) == ("JOIN", "236.00", [(h["id"], "B-0001", "226.00")])
    assert [c["source_id"] for c in shown(w, h)["candidates"]] == [src] and [c["id"] for c in form(w, source=src)["candidates"]] == [h["id"]]
    # pressed without a decision it still waits
    assert (call(w, "bill_do", action="BOOK", source=src)["outcome"], kinds(w)) == ("WAIT", ["BILL"])
    r = did(do(w, h, "JOIN", version_no=1, source=src))
    assert (r["total"], r["hst"], r["joined"], last(w, h["entry_no"])) == ("236.00", "27.15", True, (2, "POSTED", [("Office", 20885, 0, None), ("HST", 2715, 0, "ITC"), (OWED, 0, 23600, None)]))
    assert do(w, h, "JOIN", source=src)["outcome"] == "UNCHANGED" and web(w, "bill_list", view="WAITS")["count"] == 0
    # the next one is a bill of its own: the person says so
    k = owed(w, s, "80.00", "2026-06-20")
    two, _ = read(w, "Birch Print Shop", "95.00", "2026-06-25", "BP-79")
    assert press(w, two)["bill"]["why"] == "JOIN"
    b = did(call(w, "bill_do", action="BOOK", source=two, apart=True))
    assert (b["id"] != k["id"], b["total"], record(w, k)["missing"], kinds(w)) == (True, "95.00", True, ["BILL"] * 3)
    x = do(w, h, "JOIN", source=two)
    assert (x["code"], x["reason"]) == ("E-BILL-STATE", "JOIN")


def test_a_paper_is_known_by_its_number_or_by_a_like_name_and_the_same_amount(bil):
    w = firm(bil, "BLD")
    s = add(w, "SUPPLIER", "Alder Glass")
    a, b = owed(w, s, "50.00", "2026-05-04", number="AG 100"), owed(w, s, "50.00", "2026-05-05", number="AG-101")
    src, x = booked(w, "Alder Glass", "50.00", "2026-06-20", "AG101")
    assert (x["joined"], x["id"], record(w, a)["missing"]) == (True, b["id"], True)  # the number, not the day
    # another number is another bill
    _, y = booked(w, "Alder Glass", "50.00", "2026-05-06", "AG-102")
    assert "joined" not in y and web(w, "bill_list")["count"] == 3
    # a name that only contains the other one is asked, never joined by itself; joined, the bill keeps the supplier that a person chose
    c = owed(w, s, "61.00", "2026-06-01")
    src, _ = read(w, "Alder Glass of Canada Ltd.", "61.00", "2026-06-02", "77")
    assert press(w, src)["bill"]["why"] == "JOIN"
    r = did(do(w, c, "JOIN", source=src))
    assert (r["customer"], r["customer_id"], r["number"]) == ("Alder Glass", s["id"], "77")


def test_a_bill_by_hand_can_be_changed_and_taken_out_and_the_waiting_paper_takes_its_place(bil):
    w = firm(bil, "BLE")
    s = add(w, "SUPPLIER", "Birch Print Shop", account=acc(w, "Advertising"))
    h = owed(w, s, "113.00", "2026-06-10", None, tax="13.00")
    assert booked_lines(w, h)[0] == ("Advertising", 10000, 0, None)  # the usual account of the supplier
    v = {"supplier": s["id"], "day": "2026-06-10", "amount": "120.00", "tax": "13.80", "account": acc(w, "Office")}
    assert faults(do(w, h, "CHANGE", version_no=1, values=v)) == {"reason": WHY}
    r = did(do(w, h, "CHANGE", version_no=1, values=v, reason="The price went up"))
    assert (r["version_no"], r["total"], last(w, h["entry_no"])) == (2, "120.00", (2, "POSTED", [("Office", 10620, 0, None), ("HST", 1380, 0, "ITC_WAITS"), (OWED, 0, 12000, None)]))
    assert do(w, h, "CHANGE", version_no=2, values=v)["outcome"] == "UNCHANGED"
    x = do(w, h, "CHANGE", version_no=1, values=v, reason="Too late")
    assert (x["code"], x["version_no"]) == ("E-STATE-TRANSITION", 2)
    src, _ = read(w, "Birch Print Shop", "95.00", "2026-06-12", "BP-80")
    assert press(w, src)["bill"]["why"] == "JOIN"
    assert faults(do(w, h, "VOID", version_no=2)) == {"reason": WHY}
    did(do(w, h, "VOID", version_no=2, reason="It was never delivered"))
    assert do(w, h, "VOID", reason="Again")["outcome"] == "UNCHANGED" and (stand(w, h), kinds(w)) == (("VOID", None), [])
    assert do(w, h, "CHANGE", version_no=3, values=v, reason="Once more")["code"] == "E-BILL-STATE"
    # nothing stops the paper any more: the daily run books it
    assert (web(w, "bill_list", view="WAITS")["ready"], web(w, "bill_list", state="VOID")["count"]) == (1, 1)
    step(w["inst"], "TICK")
    assert (kinds(w), web(w, "bill_list", view="WAITS")["count"], web(w, "bill_list")["sums"]["open"]) == (["BILL"], 0, "95.00")
    step(w["inst"], "TICK")
    assert kinds(w) == ["BILL"]
    b, = web(w, "bill_list")["rows"]
    x = do(w, b, "VOID", version_no=b["version_no"], reason="Take it out")  # a bill with a paper goes through the review of the paper
    assert (x["code"], x["reason"]) == ("E-BILL-STATE", "VOID")


def test_the_same_press_twice_books_one_bill(bil):
    s = add(bil, "SUPPLIER", "Twice Pressed Ltd.")
    new, before = str(uuid.uuid4()), count(bil, "tfai_entry")
    v = {"supplier": s["id"], "day": "2026-06-10", "amount": "10.00", "account": acc(bil, "Office")}
    with ThreadPoolExecutor(3) as pool:
        r = list(pool.map(lambda _: call(bil, "bill_do", action="RECORD", new_id=new, values=v), range(3)))
    assert sorted(x["outcome"] for x in r) == ["RECORDED", "UNCHANGED", "UNCHANGED"] and {x["record"]["id"] for x in r} == {new} and count(bil, "tfai_entry") == before + 1
    src, _ = read(bil, "Thrice Pressed Ltd.", "11.00", "2026-06-10", "TP-1")
    with ThreadPoolExecutor(3) as pool:
        r = list(pool.map(lambda _: press(bil, src), range(3)))
    assert sorted(x["outcome"] for x in r) == ["RECORDED", "UNCHANGED", "UNCHANGED"] and count(bil, "tfai_entry") == before + 2


# ---------------------------------------------------------------- 4. credit notes of suppliers (R-262)
# 16.47
def test_the_credit_note_of_a_supplier_lowers_the_open_bill_and_the_cost(bil):
    first, a = booked(bil, "Slate Bindery", "113.00", "2026-06-02", "SB-7", net="100.00", tax="13.00")
    _, n = booked(bil, "Slate Bindery", "-56.50", "2026-06-20", "CN-1", net="-50.00", tax="-6.50")
    assert (n["kind"], last(bil, n["entry_no"])) == ("CREDIT", (1, "POSTED", [("Office", 0, 5000, None), ("HST", 0, 650, "ITC"), (OWED, 5650, 0, None)]))
    s, c = shown(bil, a), shown(bil, n)
    assert (s["record"]["open"], s["record"]["credited"], [(x["id"], x["used"]) for x in s["credits"]]) == ("56.50", "56.50", [(n["id"], "56.50")])
    assert (c["record"]["state"], c["record"]["total"], "open" in c["record"], c["of"]["number"]) == ("CREDIT", "56.50", False, "SB-7")
    # what was settled stays right: the invoice cannot leave the books below its credit note
    x = pressed_no(bil, first, "REJECTED", note="Not ours")
    assert (x["code"], x["number"], [(i["kind"], i["no"]) for i in x["items"]]) == ("E-BILL-PAID", "SB-7", [("CREDIT", "CN-1")]) and stand(bil, a)[1] == "56.50"
    # a credit note above what is open stands as credit until a person says which bill it lowers
    _, m = booked(bil, "Slate Bindery", "-113.00", "2026-06-25", "CN-2", net="-100.00", tax="-13.00")
    assert booked_lines(bil, m) == [("Office", 0, 10000, None), ("HST", 0, 1300, "ITC"), (AHEAD, 11300, 0, None)] and stand(bil, a)[1] == "56.50"
    f = form(bil, id=m["id"])
    assert [(x["id"], x["open"]) for x in f["choices"]["bills"]] == [(a["id"], "56.50")]
    assert faults(do(bil, m, "CHANGE", version_no=1, values={"from": str(uuid.uuid4())}, reason="For the first")) == {"from": "Choose an open bill of the list."}
    did(do(bil, m, "CHANGE", version_no=1, values={"from": a["id"]}, reason="For the first"))
    assert booked_lines(bil, m)[2:] == [(OWED, 5650, 0, None), (AHEAD, 5650, 0, None)] and stand(bil, a) == ("CREDITED", "0.00")
    # the rest pays the next bill, and then the credit note cannot take it back
    _, b = booked(bil, "Slate Bindery", "60.00", "2026-06-28", "SB-8")
    who = record(bil, b)["customer_id"]
    u = settle(bil, "CREDIT_USE", {"customer": who, "day": "2026-07-01", "currency": "CAD", "shares": share(b, "56.50")}, side="EXPENSE")
    assert sorted(booked_lines(bil, u)) == [(AHEAD, 0, 5650, None), (OWED, 5650, 0, None)] and stand(bil, b) == ("PARTLY_PAID", "3.50")
    x = web(bil, "settle_list", side="EXPENSE", customer=who, view="CUSTOMER")["sums"]
    assert [(y["currency"], y["open"], y["paid"], y.get("credit")) for y in x] == [("CAD", "3.50", "0.00", None)]
    src = record(bil, m)["source_id"]
    assert pressed_no(bil, src, "REJECTED", note="Not for us")["code"] == "E-SETTLE-CREDIT"


def test_a_supplier_can_give_the_credit_back_as_money(bil):
    _, n = booked(bil, "Returned Goods Co.", "-56.50", "2026-06-20", "RG-1", net="-50.00", tax="-6.50")
    assert booked_lines(bil, n)[-1] == (AHEAD, 5650, 0, None)
    who = record(bil, n)["customer_id"]
    r = settle(bil, "REFUND", {"customer": who, "day": "2026-07-02", "account": money(bil), "amount": "56.50"}, side="EXPENSE")
    assert sorted(booked_lines(bil, r)) == [("Chequing", 5650, 0, None), (AHEAD, 0, 5650, None)]
    x = tell(bil, "REFUND", {"customer": who, "day": "2026-07-02", "account": money(bil), "amount": "1.00"}, side="EXPENSE")
    assert faults(x) == {"amount": "On this day only 0.00 of the credit is there."}


# ---------------------------------------------------------------- 5. payments to suppliers (R-262)
def test_a_payment_to_a_supplier_closes_its_bills_and_may_hold_a_fee_or_money_paid_ahead(bil):
    s = add(bil, "SUPPLIER", "Harbour Freight Lines")
    a, b = owed(bil, s, "400.00", "2026-05-01"), owed(bil, s, "300.00", "2026-06-01")
    v = {"customer": s["id"], "day": "2026-06-10", "account": money(bil)}
    f = web(bil, "settle_list", view="FORM", kind="PAYMENT", side="EXPENSE", values={**v, "amount": "500.00"})
    assert [(i["id"], i.get("share")) for i in f["invoices"]] == [(a["id"], "400.00"), (b["id"], "100.00")]  # the oldest bill first
    p = settle(bil, "PAYMENT", {**v, "amount": "500.00", "shares": share(a, "400.00") + share(b, "100.00")}, side="EXPENSE")
    assert (p["side"], sorted(booked_lines(bil, p)), stand(bil, a), stand(bil, b)) == ("EXPENSE", [("Chequing", 0, 50000, None), (OWED, 10000, 0, None), (OWED, 40000, 0, None)], ("PAID", "0.00"), ("PARTLY_PAID", "200.00"))
    # 203.00 left the bank for 200.00: the fee of the transfer
    v = {**v, "day": "2026-06-20", "amount": "203.00", "shares": share(b, "200.00")}
    f = web(bil, "settle_list", view="FORM", kind="PAYMENT", side="EXPENSE", values=v)
    assert (f["ask"], f["figures"]["rest"]) == ("REST", "3.00")
    q = settle(bil, "PAYMENT", {**v, "difference": "FEE"}, side="EXPENSE")
    assert sorted(booked_lines(bil, q)) == [("Bank fees and interest", 300, 0, None), ("Chequing", 0, 20300, None), (OWED, 20000, 0, None)] and stand(bil, b) == ("PAID", "0.00")
    # paid ahead: it stands as credit at the supplier and is no cost
    r = settle(bil, "PAYMENT", {**v, "amount": "50.00", "shares": [], "deposit": "YES"}, side="EXPENSE")
    assert sorted(booked_lines(bil, r)) == [("Chequing", 0, 5000, None), (AHEAD, 5000, 0, None)]
    # a paid bill cannot be taken out or lowered below what was paid; the refusal names the payments
    x = do(bil, b, "VOID", version_no=1, reason="Not delivered")
    assert (x["code"], [(i["kind"], i["no"], i["side"]) for i in x["items"]]) == ("E-BILL-PAID", [("PAYMENT", p["no"], "EXPENSE"), ("PAYMENT", q["no"], "EXPENSE")])
    x = do(bil, a, "CHANGE", version_no=1, values={"amount": "399.99"}, reason="One cent less")
    assert (x["code"], x["id"]) == ("E-BILL-PAID", a["id"]) and record(bil, a)["total"] == "400.00"
    did(call(bil, "settle_do", id=q["id"], action="VOID", version_no=1, reason="Entered twice"))
    assert stand(bil, b)[1] == "200.00"
    # nothing is written off here, and no receipt is given for money that the company paid
    x = tell(bil, "WRITE_OFF", {"invoice": b["id"], "why": "No"}, side="EXPENSE", seen="CAD 200.00")
    assert (x["code"], x["field"]) == ("E-INPUT", "kind")


# 16.45
def test_what_is_to_be_paid_stands_by_its_weeks_beside_the_balance_of_the_bank(bil):
    w = firm(bil, "BLF")
    post(w, kind="OPENING", date="2026-01-01", description="Opening balances", lines=[dr(money(w), "1000.00"), cr(acc(w, "Retained earnings"), "1000.00")])
    s, t = add(w, "SUPPLIER", "Maple Freight"), add(w, "SUPPLIER", "Juniper Rent")
    due = (("100.00", "2026-06-20", "2026-07-06"), ("200.00", "2026-06-21", "2026-07-10"), ("300.00", "2026-07-01", "2026-07-14"), ("400.00", "2026-07-02", "2026-07-16"), ("500.00", "2026-07-03", "2026-07-22"), ("600.00", "2026-07-05", "2026-07-29"))
    b = [owed(w, t if x == "600.00" else s, x, day, due=end) for x, day, end in due]
    r = web(w, "bill_list", view="TOPAY")
    assert (r["count"], r["sum"], [x["total"] for x in r["rows"]], r["rows"][0]["by_day"]) == (6, "2,100.00", ["100.00", "200.00", "300.00", "400.00", "500.00", "600.00"], "2026-07-06")
    assert [(x.get("from"), x.get("to"), x.get("late"), x["count"], x["sum"]) for x in r["weeks"]] == [
        (None, None, True, 1, "100.00"), ("2026-07-06", "2026-07-12", None, 1, "200.00"), ("2026-07-13", "2026-07-19", None, 2, "700.00"), ("2026-07-20", "2026-07-26", None, 1, "500.00"), ("2026-07-27", "2026-08-02", None, 1, "600.00")]
    assert {x["name"]: (x["special"], x["balance"]) for x in r["balances"]}["Chequing"] == ("BANK", "1,000.00") and r["recorded"] == {"count": 0, "sum": "0.00"}
    x = web(w, "bill_list")
    assert (x["states"], x["sums"]) == ({"OPEN": 6, "OVERDUE": 1, "MISSING": 6}, {"open": "2,100.00", "overdue": "100.00", "soon": "900.00", "missing": 6, "waits": 0})
    # the list finds a supplier, a number, an account and an amount
    found = lambda **p: [y["total"] for y in web(w, "bill_list", **p)["rows"]]
    assert (found(q="juniper"), found(q="b-0002"), found(q="500.0"), found(state="OVERDUE"), found(customer=t["id"]), found(q="nobody"), len(found(q="office"))) == (["600.00"], ["200.00"], ["500.00"], ["100.00"], ["600.00"], [], 6)
    # one is marked as paid today: it leaves the list and waits for its bank line
    settle(w, "PAYMENT", {"customer": s["id"], "day": "2026-07-10", "account": money(w), "amount": "200.00", "shares": share(b[1], "200.00")}, side="EXPENSE")
    r = web(w, "bill_list", view="TOPAY")
    assert (r["count"], r["sum"], r["recorded"], {x["name"]: x["balance"] for x in r["balances"]}["Chequing"]) == (5, "1,900.00", {"count": 1, "sum": "200.00"}, "800.00")
    st = bank(w, "2026-07-01", "2026-07-10", [("2026-07-10", "ONLINE BANKING", "-200.00")], "1000.00")
    confirm(w, st, "ONLINE BANKING")
    r = web(w, "bill_list", view="TOPAY")
    assert (r["recorded"]["count"], {x["name"]: x["balance"] for x in r["balances"]}["Chequing"], sorted(kinds(w))) == (0, "800.00", ["BILL"] * 6 + ["OPENING", "PAYMENT"])
    c = web(w, "settle_list", side="EXPENSE", customer=s["id"], view="CUSTOMER")
    assert (c["customer"]["name"], c["papers_all"], c["rows_all"], [(y["open"], y.get("overdue"), y["paid"]) for y in c["sums"]]) == ("Maple Freight", 5, 1, [("1,300.00", "100.00", "200.00")])


# ---------------------------------------------------------------- 6. bank lines (R-265)
# 16.55, 16.56
def test_one_press_books_what_is_open_and_the_next_press_only_the_payment(bil):
    w = firm(bil, "BLG")
    read(w, "Alder Supplies", "113.00", "2026-05-04", "AL-104", net="100.00", tax="13.00")
    _, rid = sell(w, "Fir Lodge Ltd.", "226.00", "2026-05-06", "F-601", tax="26.00", subtotal="200.00", own=False, confirm=False)
    ai(w, rid, account="Sales and services")
    x = lst(w, 2026)
    a, s = rows(x)["Alder Supplies"], rows(x)["Fir Lodge Ltd."]
    r = pressed(w, pick(a, payment="OPEN", lines=None), pick(s, payment="OPEN", lines=None), year=2026)
    assert (x["books"], r["counts"]["invoices"], r["left"], sorted(kinds(w))) == ("OWN", 2, [], ["BILL", "INVOICE"])
    b, = web(w, "bill_list")["rows"]
    i, = web(w, "bill_list", side="INCOME")["rows"]
    assert [(y["date"], y["open"], y["entry_no"] > 0) for y in (b, i)] == [("2026-05-04", "113.00", True), ("2026-05-06", "226.00", True)] and (balance(w, OWED), balance(w, "Customers owe us")) == (-11300, 22600)
    # the next statement brings the line with the number of the bill
    bank(w, "2026-05-01", "2026-05-31", [("2026-05-20", "ALDER SUPPLIES AL-104", "-113.00"), ("2026-05-21", "UNKNOWN SHOP", "-7.00")], "0.00")
    y = rows(lst(w, 2026), "MATCHED")["Alder Supplies"]
    assert (y["key"][:4], y["booked"], bool(y["given"]), y["payment"], y["tick"], [z["text"] for z in y["lines"]]) == ("DOC:", True, True, "BANK", True, ["ALDER SUPPLIES AL-104"])
    r = pressed(w, pick(y), year=2026)
    assert (r["counts"]["invoices"], r["counts"]["payments"], r["left"], sorted(kinds(w))) == (0, 1, [], ["BILL", "INVOICE", "PAYMENT"])
    assert (stand(w, b), balance(w, OWED), balance(w, "Chequing"), balance(w, "Office"), balance(w, WAIT)) == (("PAID", "0.00"), 0, -11300, 10000, 0)
    p, = shown(w, b)["settled"]["rows"]
    assert (p["origin"], p["proved"], p["line"]["day"], p["share"]) == ("BANK", True, "2026-05-20", "113.00")
    assert "Alder Supplies" not in rows(lst(w, 2026), "MATCHED") and pressed(w, pick(y), year=2026)["outcome"] == "UNCHANGED" and len(kinds(w)) == 3


def test_invoice_and_bank_line_together_are_one_bill_and_one_payment(bil):
    w = firm(bil, "BLH")
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-12", "CEDAR PAPER CP-9", "-113.00"), ("2026-05-14", "CHEQUE 105", "-226.00"), ("2026-05-16", "CHEQUE 106", "-40.00"), ("2026-05-18", "CHEQUE 107", "-75.00")], "0.00")
    read(w, "Cedar Paper", "113.00", "2026-05-04", "CP-9", net="100.00", tax="13.00")
    r = pressed(w, pick(rows(lst(w, 2026), "MATCHED")["Cedar Paper"]), year=2026)
    assert (r["confirmed"], r["left"], sorted(kinds(w)), web(w, "bill_list", state="PAID")["count"]) == (1, [], ["BILL", "PAYMENT"], 1)
    # the confirmation of the bank lines offers an open bill of the same amount, and a payment that was recorded by hand
    _, b = booked(w, "Birch Print Shop", "226.00", "2026-05-06", "BP-1")
    _, c = booked(w, "Juniper Rent", "75.00", "2026-05-07", "JR-1", "Rent")
    p = settle(w, "PAYMENT", {"customer": record(w, c)["customer_id"], "day": "2026-05-17", "account": money(w), "amount": "75.00", "shares": share(c, "75.00")}, side="EXPENSE")
    o = offers(w, st)
    assert {k: (x["kind"], x["id"]) for k, x in o.items()} == {"CHEQUE 105": ("BILL", b["id"]), "CHEQUE 107": ("PAYMENT", p["id"])}
    confirm(w, st, "CHEQUE 105", "CHEQUE 107")
    assert (stand(w, b), stand(w, c), balance(w, "Chequing"), balance(w, WAIT), balance(w, OWED)) == (("PAID", "0.00"), ("PAID", "0.00"), -(11300 + 22600 + 4000 + 7500), 4000, 0)
    assert sorted(kinds(w)) == ["BILL"] * 3 + ["CLARIFY"] + ["PAYMENT"] * 3
    # the last line was money paid ahead
    q = settle(w, "PAYMENT", {"customer": record(w, b)["customer_id"], "deposit": "YES"}, side="EXPENSE", line=line(w, "CHEQUE 106"))
    assert (q["proved"], q["day"], q["amount"], balance(w, WAIT), balance(w, AHEAD)) == (True, "2026-05-16", "40.00", 0, 4000)


# 16.57
def test_an_invoice_that_a_shareholder_paid_is_owed_to_that_shareholder(bil):
    w = firm(bil, "BLI")
    who = "SHAREHOLDER:" + put(w, "SHAREHOLDER", name="Pat Birch", relation="SHAREHOLDER", account="Company owes the owner")
    bank(w, "2026-05-01", "2026-05-31", [("2026-05-20", "SOMETHING ELSE", "-9.00")], "0.00")
    read(w, "Sorrel Books", "56.50", "2026-05-05", "SB-1", net="50.00", tax="6.50")
    x = lst(w, 2026)
    assert [p["key"] for p in x["persons"]] == [who]
    r = pressed(w, pick(rows(x)["Sorrel Books"], payment="PERSON", person=who, lines=None), year=2026)
    assert (r["confirmed"], r["left"], kinds(w)) == (1, [], ["BILL"])
    b, = web(w, "bill_list")["rows"]
    assert booked_lines(w, b) == [("Office", 5000, 0, None), ("HST", 650, 0, "ITC"), ("Company owes the owner", 0, 5650, None)] and balance(w, "Chequing") == 0
    assert (b["state"], b["payer"]["person"], b["payer"]["name"]) == ("PAID", who, "Pat Birch")


# 16.61, 16.62, 16.65
def test_a_purchase_without_an_invoice_is_a_cost_without_tax_until_its_receipt_arrives(bil):
    w = firm(bil, "BLJ")
    bank(w, "2026-05-01", "2026-05-31", [("2026-05-14", "TOOLSHED 22", "-56.50"), ("2026-05-20", "PAPERIE", "-20.00")], "0.00")
    a, b = rows(lst(w, 2026), "LINE")["TOOLSHED 22"], rows(lst(w, 2026), "LINE")["PAPERIE"]
    r = pressed(w, pick(a, account="Office", note="Cash register without a receipt"), year=2026)
    assert (r["counts"]["no_invoice"], r["left"], kinds(w)) == (1, [], ["COST"])
    no = w["inst"].sql("SELECT entry_no FROM tfai_entry_source WHERE company_id = %s AND source_id = %s", [w["bk"].cid, a["key"][5:]])[0][0]
    assert last(w, no)[1:] == ("POSTED", [("Chequing", 0, 5650, None), ("Office", 5650, 0, None)])  # 56.50 cost, no HST
    assert [(x["text"], x["amount"], x["account"]) for x in lst(w, 2026, view="NO_INVOICE")["rows"]] == [("TOOLSHED 22", "56.50", "Office")]
    # the mark ends with a reason: the line waits again; marked once more it is a cost again, under the same number
    pressed(w, {"key": a["key"], "undo": True, "reason": "The receipt is expected"}, year=2026)
    assert (kinds(w), balance(w, WAIT), balance(w, "Office")) == (["CLARIFY"], 5650, 0)
    r = pressed(w, pick(rows(lst(w, 2026), "LINE")["TOOLSHED 22"], account="Repairs"), pick(b, account="Office"), year=2026)
    assert (r["counts"]["no_invoice"], kinds(w), last(w, no)[2][1], balance(w, WAIT)) == (2, ["COST", "COST"], ("Repairs", 5650, 0, None), 0)
    # 16.62: the receipt of 50.00 and 6.50 HST: one purchase, the tax counts from now on
    read(w, "Toolshed Supply", "56.50", "2026-05-14", "TS-1", "Repairs", net="50.00", tax="6.50")
    x = rows(lst(w, 2026), "MATCHED")["Toolshed Supply"]
    assert x["lines"][0]["marked"] is True
    r = pressed(w, pick(x), year=2026)
    assert (r["confirmed"], r["left"], sorted(kinds(w))) == (1, [], ["BILL", "COST", "PAYMENT"])
    assert (balance(w, "Repairs"), balance(w, "HST"), balance(w, OWED), balance(w, "Chequing"), balance(w, "Office"), sorted(last(w, no)[2])) == (5000, 650, 0, -5650 - 2000, 2000, [("Chequing", 0, 5650, None), (OWED, 5650, 0, None)])
    assert lst(w, 2026)["no_invoice"] == {"count": 1, "sums": [{"currency": "CAD", "total": "20.00"}]}
    # 16.65: the paper of another name is added to its purchase; in a closed year neither the paper nor the mark moves
    read(w, "Sagebrush Retail", "20.00", "2026-05-19", "SR-1", net="17.70", tax="2.30")
    lock(w, "2026-01-01", "2026-12-31")
    try:
        shut = lst(w, 2026, view="CHOOSE", key=b["key"])
        r = pressed(w, pick(shut["rows"][0], payment="BANK", lines=[shut["line"]["token"]]), year=2026)
        assert (r["outcome"], [z["code"] for z in r["left"]]) == ("UNCHANGED", ["E-YEAR-LOCKED"])
        assert left(pressed(w, {"key": b["key"], "undo": True, "reason": "Synthetic"}, year=2026)) == {b["key"]: "E-YEAR-LOCKED"} and balance(w, "Office") == 2000
    finally:
        lock(w, "2026-01-01", "2026-12-31", "UNLOCK")
    c = lst(w, 2026, view="CHOOSE", key=b["key"])
    r = pressed(w, pick(c["rows"][0], payment="BANK", lines=[c["line"]["token"]]), year=2026)
    assert (r["confirmed"], r["left"], sorted(kinds(w))) == (1, [], ["BILL", "BILL", "PAYMENT", "PAYMENT"])
    assert (balance(w, "Office"), balance(w, "HST"), balance(w, "Chequing"), balance(w, OWED), balance(w, WAIT), lst(w, 2026)["no_invoice"]["count"]) == (1770, 880, -7650, 0, 0, 0)


def test_the_press_asks_for_the_first_day_of_use_before_it_books_anything(bil):
    w = firm(bil, "BLK")
    st = bank(w, "2026-05-01", "2026-05-31", [("2026-05-20", "QUARRY COMPUTERS QC-10", "-2260.00")], "0.00")
    src, _ = read(w, "Quarry Computers", "2260.00", "2026-05-12", "QC-10", "Computers", net="2000.00", tax="260.00", due_date="2026-06-12", lines=[("Laptop computer", "2000.00")])
    x = rows(lst(w, 2026), "QUESTION")["Quarry Computers"]
    r = pressed(w, pick(x), year=2026)
    assert (r["outcome"], left(r), kinds(w), form(w, source=src)["why"]) == ("UNCHANGED", {x["key"]: "E-BILL-ASSET"}, [], "REVIEW")
    a = press(w, src, asset={"class": "50", "in_service": "2026-05-13"})["bill"]
    assert (a["outcome"], [k for k in kinds(w)]) == ("RECORDED", ["BILL"]) and len(register(w, "ASSET")) == 1
    assert {k: y["id"] for k, y in offers(w, st).items()} == {"QUARRY COMPUTERS QC-10": a["id"]}


# ---------------------------------------------------------------- 7. every field (F-500, F-507, F-519, F-520)
def test_every_field_of_a_bill_by_hand_says_what_is_wrong(bil):
    s = add(bil, "SUPPLIER", "Field Check Ltd.")
    office, tools = acc(bil, "Office"), acc(bil, "Computers")
    good = {"supplier": s["id"], "day": "2026-06-10", "amount": "113.00", "tax": "13.00", "account": office}
    check = lambda **v: {x["field"]: x["says"] for x in form(bil, values={**good, **v})["faults"]}
    assert check() == {}
    first = {x["field"]: x["says"] for x in form(bil, values={})["faults"]}
    assert first == {"supplier": "Choose a supplier.", "day": "Enter the day of the bill.", "amount": "Enter the amount of the bill.", "account": "Choose an account."}
    owed(bil, s, "5.00", "2026-06-10", number="FC-1")
    ref = web(bil, "bill_list", customer=s["id"])["rows"][0]["ref"]
    for v, field, says in (
            ({"supplier": str(uuid.uuid4())}, "supplier", "Choose a supplier."),
            ({"day": "2026-13-01"}, "day", "Enter a day in the form 2026-07-15."),
            ({"day": "2026-07-11"}, "day", "This day is too far ahead. Choose a day up to 2026-07-10."),
            ({"day": "2025-06-10"}, "day", "The books of 2025 are not kept here. Choose a day from 2026-01-01."),
            ({"due": "2026-06-09"}, "due", "The due date is before the day of the bill."),
            ({"due": "2036-07-01"}, "due", "The due date is at most ten years later."),
            ({"amount": "0.00"}, "amount", "Enter the amount of the bill."),
            ({"amount": "about 100"}, "amount", "Enter an amount from 0.00 to 999,999,999.99."),
            ({"amount": "113.005"}, "amount", "An amount in CAD has at most 2 decimals."),
            ({"tax": "113.00"}, "tax", "The GST/HST is part of the amount and below it."),
            ({"tax": "x"}, "tax", "Enter an amount from 0.00 to 999,999,999.99."),
            ({"currency": "ZZZ"}, "currency", "Choose a currency of the list."),
            ({"currency": "EUR"}, "day", "There is no rate for this day. Enter one with its source."),
            ({"number": "fc 1"}, "number", f"This supplier has a bill with this number already: {ref}."),
            ({"number": "9" * 121}, "number", "At most 120 characters; 121 were typed."),
            ({"note": "n" * 401}, "note", "At most 400 characters; 401 were typed."),
            ({"note": "For 046 454 286"}, "note", "A social insurance number does not belong here."),
            ({"account": money(bil)}, "account", "Choose a cost or asset account of the list."),
            ({"account": ""}, "account", "Choose an account.")):
        assert check(**v).get(field) == says, (v, check(**v))
    # the lines; 100.00 without the GST/HST
    of = lambda *l, **v: check(lines=list(l), **v)
    for l, field, says in (
            ([], "lines", "Add at least one line."),
            ([{"account": office}] * 201, "lines", "At most 200 lines."),
            ([{"amount": "100.00"}], "lines_1_account", "Choose an account."),
            ([{"account": money(bil), "amount": "100.00"}], "lines_1_account", "Choose a cost or asset account of the list."),
            ([{"account": office}, {"account": office}], "lines_2_amount", "Enter the amount. Only one line can take the rest."),
            ([{"account": office, "amount": "much"}], "lines_1_amount", "Enter an amount, for example 120.00."),
            ([{"account": office, "amount": "90.00"}], "lines", "The lines add up to 90.00, the bill without GST/HST is 100.00. The difference is 10.00."),
            ([{"account": office, "amount": "120.00"}, {"account": office}], "lines_2_amount", "The other lines are 20.00 above the bill."),
            ([{"account": office, "amount": "100.00"}, {"account": office}], "lines_2_amount", "Nothing is left for this line."),
            ([{"account": office, "hst": "MAYBE"}], "lines_1_hst", "Choose yes or no."),
            ([{"account": office, "tag": "t" * 61}], "lines_1_tag", "At most 60 characters; 61 were typed."),
            ([{"account": office, "note": "n" * 301}], "lines_1_note", "At most 300 characters; 301 were typed."),
            ([{"account": office, "from": "2026-07-01"}], "lines_1_to", "Enter the first and the last day."),
            ([{"account": office, "to": "2026-07-01"}], "lines_1_from", "Enter the first and the last day."),
            ([{"account": office, "from": "July", "to": "2026-07-31"}], "lines_1_from", "Enter a day in the form 2026-07-15."),
            ([{"account": office, "from": "2026-07-01", "to": "2026-06-30"}], "lines_1_to", "The last day is before the first day."),
            ([{"account": office, "from": "2026-07-01", "to": "2036-12-31"}], "lines_1_to", "At most ten years."),
            ([{"account": tools, "from": "2026-07-01", "to": "2026-12-31", "class": "50", "in_service": "2026-06-10"}], "lines_1_from", "Only a cost can be spread over months."),
            ([{"account": office, "amount": "-10.00", "from": "2026-07-01", "to": "2026-12-31"}, {"account": office, "amount": "110.00"}], "lines_1_from", "Only an amount above 0.00 can be spread over months."),
            ([{"account": tools, "class": "computer", "in_service": "2026-06-10"}], "lines_1_class", "At most 6 characters; 8 were typed."),
            ([{"account": tools, "class": "50a", "in_service": "2026-06-10"}], "lines_1_class", "Enter the class as a number, for example 50 or 14.1."),
            ([{"account": tools, "class": "50"}], "lines_1_in_service", "Enter the first day of use."),
            ([{"account": tools, "in_service": "2026-06-10"}], "lines_1_class", "Enter the class, for example 50 for computers."),
            ([{"account": tools, "class": "50", "in_service": "2026-06-10", "category": "TOY"}], "lines_1_category", "Choose an entry of the list."),
            ([{"account": tools, "class": "50", "in_service": "2026-06-10", "name": "n" * 121}], "lines_1_name", "At most 120 characters; 121 were typed.")):
        assert of(*l).get(field) == says, (l[:2], of(*l))
    assert check(lines="one") == {"lines": "A list is expected."} and of("one")["lines_1_account"] == "A list is expected."
    assert of({"account": tools, "class": "50", "in_service": "2026-06-10"}) == {} and of({"account": office, "amount": "1,00"}).keys() == {"lines_1_amount"}
    # a refused form is not stored, and what was typed comes back
    before = count(bil, "tfai_bill")
    f = form(bil, values={**good, "amount": "about 100", "note": "Mine"})
    assert (f["values"]["note"], faults(hand(bil, s, "about 100", "2026-06-10")), count(bil, "tfai_bill")) == ("Mine", {"amount": "Enter an amount from 0.00 to 999,999,999.99."}, before)


def test_wrong_requests_are_refused_by_name(bil):
    s = add(bil, "SUPPLIER", "Request Check Ltd.")
    b = owed(bil, s, "5.00", "2026-06-10")
    src, a = booked(bil, "Request Paper Ltd.", "6.00", "2026-06-10", "RP-1")
    v = {"supplier": s["id"], "day": "2026-06-10", "amount": "1.00", "account": acc(bil, "Office")}
    for p, code, field in (({"side": "BOTH"}, "E-INPUT", "side"), ({"view": "GRID"}, "E-INPUT", "view"), ({"state": "LOST"}, "E-INPUT", "state"), ({"q": "q" * 121}, "E-INPUT", "q"), ({"id": str(uuid.uuid4())}, "E-NOT-FOUND", "id"),
                           ({"view": "FORM", "id": str(uuid.uuid4())}, "E-NOT-FOUND", "id"), ({"view": "FORM", "source": str(uuid.uuid4())}, "E-NOT-FOUND", "source"), ({"view": "FORM", "values": {"payer": "CASH"}}, "E-INPUT", "payer"),
                           ({"view": "FORM", "source": src, "values": {"amount": "7.00"}}, "E-INPUT", "amount")):
        x = call(bil, "bill_list", **p)
        assert (x["code"], x["field"]) == (code, field), (p, x)
    for p, code, field in (({"action": "SAVE"}, "E-INPUT", "action"), ({"action": "RECORD", "values": v}, "E-INPUT", "new_id"), ({"action": "RECORD", "new_id": str(uuid.uuid4()), "values": {**v, "auto": "YES"}}, "E-INPUT", "auto"),
                           ({"action": "JOIN", "id": b["id"]}, "E-INPUT", "source"), ({"action": "VOID", "id": str(uuid.uuid4()), "reason": "Nothing there"}, "E-NOT-FOUND", "id")):
        x = call(bil, "bill_do", **p)
        assert (x["code"], x["field"]) == (code, field), (p, x)
    assert do(bil, b, "APART", version_no=1, reason="Nothing joined")["code"] == "E-BILL-STATE"
    assert faults(do(bil, a, "CHANGE", version_no=1, values={"payer": "SHAREHOLDER:" + str(uuid.uuid4())}, reason="Someone")) == {"payer": "Choose the person who paid."}
    # an AI reads the bills and writes none
    owner, cid = bil["bk"].owner, bil["bk"].cid
    assert bil["inst"].call(owner, "bill_list", company_id=cid)["ok"] and bil["inst"].call(owner, "bill_do", company_id=cid, action="VOID", id=b["id"], version_no=1, reason="Because")["code"] == "E-USER-ACTION-REQUIRED"


def test_a_company_whose_books_are_kept_elsewhere_sees_the_pages_and_books_nothing(bil):
    n = {"inst": bil["inst"], "bk": Books(bil["inst"], "BLW")}
    x, l = call(n, "bill_do", action="BOOK"), web(n, "bill_list")
    assert (x["code"], x["reason"], l["own_books"], l["rows"]) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS", False, [])
    assert web(n, "bill_list", view="TOPAY")["count"] == 0 and web(n, "bill_list", view="WAITS")["count"] == 0


# ---------------------------------------------------------------- 8. who may do what
def test_a_user_of_a_cpa_reads_the_bills_and_the_cpa_books_them(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "blp")
    inst = w["inst"]
    s = by(w, "ada", "catalog_set", "K1", kind="SUPPLIER", values={"name": "Maple Freight"})
    assert s["ok"], s
    year = inst.sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31'", [w["K1"]])[0][0]
    v = {"supplier": s["record"]["id"], "day": "2026-06-01", "amount": "50.00"}
    told = lambda who, co, **p: by(w, who, "bill_do", co, **{"action": "RECORD", "new_id": str(uuid.uuid4()), "values": v, **p})
    assert told("ada", "K1")["code"] == "E-BOOK-SOURCE"
    assert inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["K1"], me(w, "ada")["id"], year])[0][0]["outcome"] == "RECORDED"
    v["account"] = inst.sql("SELECT id::text FROM tfai_chart_account WHERE company_id = %s AND name = 'Office'", [w["K1"]])[0][0]
    assert told("uma", "K1")["code"] == "E-AUTH-ROLE"
    r = told("ada", "K1")
    assert r["ok"] and r["record"]["open"] == "50.00", r
    b = r["record"]["id"]
    a, c = (by(w, who, "bill_list", "K1", id=b) for who in ("uma", "ada"))
    assert (a["may"], c["may"], a["record"]["total"]) == (False, True, "50.00")
    for p in ({"action": "VOID", "id": b, "version_no": 1, "reason": "I do not want it"}, {"action": "CHANGE", "id": b, "version_no": 1, "values": {"amount": "1.00"}, "reason": "Less"}, {"action": "BOOK"}):
        assert told("uma", "K1", **p)["code"] == "E-AUTH-ROLE", p
    cash = inst.sql("SELECT id::text FROM tfai_chart_account WHERE company_id = %s AND special = 'CASH'", [w["K1"]])[0][0]
    pay = {"side": "EXPENSE", "action": "RECORD", "kind": "PAYMENT", "values": {"customer": v["supplier"], "day": "2026-06-02", "account": cash, "amount": "50.00", "shares": [{"invoice": b, "amount": "50.00"}]}}
    assert by(w, "uma", "settle_do", "K1", new_id=str(uuid.uuid4()), **pay)["code"] == "E-AUTH-ROLE"
    assert by(w, "ada", "settle_do", "K1", new_id=str(uuid.uuid4()), **pay)["ok"] and by(w, "uma", "bill_list", "K1", id=b)["record"]["state"] == "PAID"
    # another company and its users see nothing of it
    for who, co in (("uri", "K1"), ("uma", "K2")):
        for p in ({}, {"id": b}, {"view": "TOPAY"}, {"view": "FORM", "id": b}):
            assert by(w, who, "bill_list", co, **p)["code"] == "E-NOT-FOUND", (who, p)
        assert by(w, who, "bill_do", co, action="VOID", id=b, reason="Not mine")["code"] == "E-AUTH-ROLE"
    assert by(w, "ada", "bill_list", "K2", id=b)["code"] == "E-NOT-FOUND"
