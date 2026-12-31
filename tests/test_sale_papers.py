# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: quotes, invoices, recurring invoices and credit notes (banking 0068: sale_book.sql, sale_run.sql, sale_act.sql; R-252 to R-257;
criteria 16.16 to 16.32; field rules F-479 to F-493, F-506, F-518). The pages have their tests in worker/test/sale.test.mjs. Every name, address, number
and amount is made up; every expected value is worked out here by hand."""
import json
import re
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from decimal import Decimal as D

import pytest

from operations import bk_agent_client as sig

from .b19_world import Books
from .h2 import MY_DRIVE, fid
from .platform_world import platform
from .test_ledger_book import lock, year_id
from .test_rights import by
from .test_trade_records import add, call, faults, picture, put, registration
from .test_wp02_intake import ag, at, bind, current_chains, ok
from .test_wp09a_backup import binding_of, register_agent
from .test_wp13_invoices import web
from .test_wp15_registers import made

NOW = datetime(2026, 7, 10, 15, tzinfo=timezone.utc)
HOME = {"bill_line1": "1 Front Street", "bill_city": "Toronto", "bill_province": "ON", "bill_postal": "M5V 1A1", "bill_country": "CA", "currency": "CAD", "terms": 30,
        "language": "EN", "taxes": ["HST_ON"]}


@pytest.fixture(scope="module")
def sw(tmp_path_factory, bootstrapped):
    """A company registered for the GST/HST whose books of 2026 are kept here; the books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "sal", ledger=False)
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    return w


@pytest.fixture(scope="module")
def plain(sw):
    """A second company of the same owner with books here: no address and no answer about the GST/HST in its settings yet."""
    w = {"inst": sw["inst"], "bk": Books(sw["inst"], "SLP")}
    own_year(w)
    return w


def own_year(w, end="2026-12-31"):
    r = w["inst"].sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [w["bk"].cid, w["bk"].owner["id"], year_id(w, end)])[0][0]
    assert r["outcome"] == "RECORDED", r


def look(w, **values):
    """The look and texts of the papers; the values that are not named stay."""
    old = web(w, "catalog_list", kind="LOOK").get("record")
    return put(w, "LOOK", **({"version_no": old["version_no"]} if old else {}), values=values)["record"]


def customer(w, name, **over):
    return add(w, "CUSTOMER", name, **{**HOME, **over})


def income(w):
    """An account of the own books under which a sale counts."""
    return next(str(i) for i, in w["inst"].sql("SELECT id FROM tfai_chart_account WHERE company_id = %s AND grp = 'INCOME' AND special IS NULL AND state = 'ACTIVE' ORDER BY id", [w["bk"].cid]))


def row(text, price, **more):
    return {"description": text, "price": price, **more}


def sale(w, kind, **values):
    r = web(w, "sale_set", kind=kind, values=values)
    assert r["outcome"] == "RECORDED", r
    return r["record"]


def invoice(w, c, *rows, **values):
    return sale(w, "INVOICE", customer=c["id"], lines=list(rows), **values)


def seen(w, r, **p):
    return web(w, "sale_list", kind=r["kind"], id=r["id"], **p)


def act(w, r, action, **p):
    return web(w, "sale_do", id=r["id"], action=action, **p)


def ready(w, r):
    """What the button of the page sends: the version and the seal of what the person sees."""
    s = seen(w, r)
    return {"id": r["id"], "action": {"INVOICE": "ISSUE", "QUOTE": "OPEN", "PLAN": "START"}[r["kind"]], "version_no": s["record"]["version_no"], "seal": s["seal"]}


def leave(w, r):
    """The draft becomes an issued invoice, an open quote or a started plan; its record."""
    a = web(w, "sale_do", **ready(w, r))
    assert a["outcome"] == "RECORDED", a
    return a["record"]


def says(x):
    return {f["field"]: f["says"] for f in x}


def check(w, kind, **values):
    return faults(call(w, "sale_set", kind=kind, values=values))


def count(w, table):
    return w["inst"].sql(f"SELECT count(*) FROM {table} WHERE company_id = %s", [w["bk"].cid])[0][0]


def entry(w, no):
    """The lines of one entry as booked: account, debit, credit, tax."""
    return w["inst"].sql("SELECT a.name, l.debit_minor, l.credit_minor, l.tax_code FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id "
                         "JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE e.company_id = %s AND e.entry_no = %s ORDER BY e.version_no, l.line_no", [w["bk"].cid, no])


def sums(paper):
    return [(s["key"], s["value"]) for s in paper["sale"]["sums"]]


def taken(figures):
    return {t["code"]: (t["base"], t["tax"]) for t in figures["taxes"]}


# ---------------------------------------------------------------- 1. the amounts of an invoice (R-252, R-254)
# 16.19
def test_an_invoice_shows_and_books_the_same_amounts(sw):
    c = customer(sw, "Nineteen Works Ltd.", email="pat@company.ca", contact="Pat Synthetic")
    d = invoice(sw, c, row("Design of a sign", "100.00"), row("Travel", "25", quantity="2"), discount="10")
    s = seen(sw, d)
    f = s["figures"]
    assert (f["lines"], f["subtotal"], f["discount"], f["tax"], f["total"]) == (["100.00", "50.00"], "150.00", "15.00", "17.55", "152.55")
    assert [(t["code"], t["short"], t["rate"], t["base"], t["tax"]) for t in f["taxes"]] == [("HST_ON", "HST", "13", "135.00", "17.55")]
    assert (s["faults"], s["missing"], s["record"]["state"], s["record"]["date"], s["record"]["end"]) == ([], [], "DRAFT", "2026-07-10", "2026-08-09")
    r = leave(sw, d)
    assert re.fullmatch(r"Tam-Y26-\d{4}", r["number"]) and (r["state"], r["total"], r["open"]) == ("ISSUED", "152.55", "152.55")
    s = seen(sw, r)
    p = s["paper"]
    assert p["title"] == f"Invoice {r['number']}" and sums(p) == [("SUBTOTAL", "150.00"), ("DISCOUNT", "-15.00"), ("TAX", "17.55"), ("TOTAL", "152.55")]
    assert (p["sale"]["sums"][1]["percent"], p["sale"]["sums"][2]["name"], p["sale"]["sums"][2]["rate"], p["sale"]["sums"][2]["number"]) == ("10", "HST", "13", sw["gst"])
    assert [(x["description"], x["quantity"], x["price"], x["amount"]) for x in p["sale"]["lines"]] == [("Design of a sign", "1", "100.00", "100.00"), ("Travel", "2", "25.00", "50.00")]
    assert entry(sw, s["entry_no"]) == [("Customers owe us", 15255, 0, None), ("Sales and services", 0, 15000, None), ("Discounts given", 1500, 0, None), ("HST", 0, 1755, "HST_ON")]
    assert sw["inst"].sql("SELECT customer, document_number, subtotal_minor, tax_minor, total_minor, made_id = id, issue_date::text, due_date::text FROM tfai_customer_invoice WHERE company_id = %s AND id = %s",
                          [sw["bk"].cid, r["id"]]) == [("Nineteen Works Ltd.", r["number"], 13500, 1755, 15255, True, "2026-07-10", "2026-08-09")]
    log = json.dumps(web(sw, "log_list", limit=200))
    assert f"Invoice draft {d['no']} prepared." in log and f"Invoice {r['number']} issued." in log


# 16.20
def test_the_tax_is_counted_once_on_the_sum_and_not_line_by_line(sw):
    c = customer(sw, "Twenty Cents Ltd.")
    f = seen(sw, invoice(sw, c, *(row(f"Copy {n}", "0.05") for n in range(3))))["figures"]
    assert (f["subtotal"], f["tax"], f["total"]) == ("0.15", "0.02", "0.17")  # line by line it would be 0.01 three times


# 16.16
def test_an_own_tax_takes_the_rate_of_the_day_of_the_invoice(sw):
    eco = add(sw, "TAX", "Eco contribution", short="ECO", rates=[{"from": "2026-01-01", "rate": "8"}, {"from": "2026-07-01", "rate": "9"}])["code"]
    levy = add(sw, "TAX", "Levy on top", short="LEVY", rates=[{"from": "2026-01-01", "rate": "10"}], on_top="YES")["code"]
    c = customer(sw, "Sixteen Rates Ltd.")
    for day, want, total, booked in (("2026-06-30", {eco: ("100.00", "8.00"), levy: ("108.00", "10.80")}, "118.80", 1880), ("2026-07-01", {eco: ("100.00", "9.00"), levy: ("109.00", "10.90")}, "119.90", 1990)):
        d = invoice(sw, c, row("Collection", "100.00", taxes=["GST_EXEMPT", eco, levy]), date=day)
        f = seen(sw, d)["figures"]
        assert (taken(f), f["total"]) == ({"GST_EXEMPT": ("100.00", "0.00"), **want}, total), day
        s = seen(sw, leave(sw, d))
        got = entry(sw, s["entry_no"])
        assert got[0][:2] == ("Customers owe us", 10000 + booked) and sum(x[2] for x in got if x[0] == "Other taxes on sales owed") == booked and not [x for x in got if x[0] == "HST"], got
        assert sw["inst"].sql("SELECT subtotal_minor, tax_minor, total_minor FROM tfai_customer_invoice WHERE id = %s", [d["id"]]) == [(10000, 0, 10000 + booked)]  # tax_minor is GST/HST only


# 16.17
def test_before_the_day_of_the_registration_no_hst_can_be_charged(sw):
    c = customer(sw, "Seventeen March Ltd.")
    v = {"customer": c["id"], "lines": [row("Advice", "100.00", taxes=["HST_ON"])]}
    with registration(sw, **{"F-036": True, "F-038": "2026-03-01"}):
        want = {"lines_1_taxes": "The company is registered for GST/HST from 2026-03-01."}
        assert check(sw, "INVOICE", **v, date="2026-02-28") == want
        assert faults(sw["inst"].call(sw["bk"].owner, "sale_set", company_id=sw["bk"].cid, kind="INVOICE", values={**v, "date": "2026-02-28"})) == want
        assert seen(sw, sale(sw, "INVOICE", **v, date="2026-03-01"))["figures"]["tax"] == "13.00"
    with registration(sw, **{"F-036": False}):
        assert check(sw, "INVOICE", **v) == {"lines_1_taxes": "The company is not registered for GST/HST. It cannot charge this tax."}


# 16.18
def test_a_new_price_of_a_product_changes_no_invoice_that_exists(sw):
    c = customer(sw, "Eighteen Hours Ltd.")
    values = {"name": "Hour of work eighteen", "price": "80.00", "description": "One hour", "income_account": income(sw)}
    p = put(sw, "PRODUCT", values=values)["record"]
    draft, other = (invoice(sw, c, {"product": p["id"]}) for _ in range(2))
    issued = leave(sw, other)
    put(sw, "PRODUCT", id=p["id"], version_no=p["version_no"], values={**values, "price": "90.00"})
    assert [seen(sw, r)["figures"]["subtotal"] for r in (draft, issued)] == ["80.00", "80.00"]
    old = seen(sw, draft)["record"]["values"]["lines"]
    r = web(sw, "sale_set", kind="INVOICE", id=draft["id"], version_no=1, values={"lines": [*old, {"product": p["id"]}]})["record"]
    assert seen(sw, r)["figures"]["lines"] == ["80.00", "90.00"] and seen(sw, issued)["paper"]["sale"]["lines"][0]["amount"] == "80.00"
    # what stands on a paper stays: a product or a customer in use is archived, not deleted
    for kind, x, no in (("PRODUCT", p, 2), ("CUSTOMER", c, 1)):
        assert call(sw, "catalog_set", kind=kind, id=x["id"], version_no=no, action="DELETE")["code"] == "E-TRADE-USED", kind


# ---------------------------------------------------------------- 2. quotes (R-253)
# 16.21
def test_a_quote_from_the_draft_to_the_invoice(sw, plain):
    w = plain
    c = customer(w, "Twenty-one Roofs Ltd.", taxes=[])
    q = sale(w, "QUOTE", customer=c["id"], title="Roof", lines=[row("Repair of the roof", "2000.00")], deposit="500")
    assert (q["state"], q["end"], q.get("number")) == ("DRAFT", "2026-08-09", None)
    before = [count(w, t) for t in ("tfai_entry", "tfai_customer_invoice", "tfai_invoice_number")]
    q = leave(w, q)
    assert (q["number"], q["state"]) == ("Q-Y26-0001", "OPEN")
    s = seen(w, q)
    assert sums(s["paper"]) == [("SUBTOTAL", "2,000.00"), ("TOTAL", "2,000.00"), ("DEPOSIT", "500.00")] and s["paper"]["title"] == "Quote Q-Y26-0001" and s["paper"]["sale"]["until"] == "August 9, 2026"
    # changed after the customer got it: a second version; the first can still be read
    v = web(w, "sale_set", kind="QUOTE", id=q["id"], version_no=1, values={"lines": [row("Repair of the roof", "2100.00")]})["record"]
    s = seen(w, v)
    assert (v["number"], v["version_no"], v["state"], [x["version_no"] for x in s["versions"] if x["paper"]], [e["event"] for e in s["events"]]) == ("Q-Y26-0001", 2, "OPEN", [2, 1], ["REVISED", "OPENED"])
    assert [dict(sums(x["paper"]))["TOTAL"] for x in (s, seen(w, v, version_no=1))] == ["2,100.00", "2,000.00"]
    assert call(w, "sale_list", kind="QUOTE", id=q["id"], version_no=9)["code"] == "E-NOT-FOUND"
    assert w["inst"].sql("SELECT variant, folder, state FROM tfai_output WHERE company_id = %s AND report = 'SALE_QUOTE' ORDER BY variant", [w["bk"].cid]) == [
        ("Q-Y26-0001", "50-Corp-Reports/2026/Quotes", "REQUESTED"), ("Q-Y26-0001-v2", "50-Corp-Reports/2026/Quotes", "REQUESTED")]
    # the answer of the customer, with the file that proves it
    assert faults(call(w, "sale_do", id=q["id"], action="ACCEPT", file=str(uuid.uuid4()))) == {"file": "Choose a file of the list."}
    assert faults(call(w, "sale_do", id=q["id"], action="ACCEPT", day="2026-07-09")) == {"day": "The day is before the day of the quote."}
    w["inst"].register(w["bk"].owner, w["bk"].cid, b"Synthetic answer of the customer", "answer-21.txt")
    file = w["inst"].sql("SELECT id::text FROM tfai_source_record WHERE company_id = %s AND original_filename = 'answer-21.txt'", [w["bk"].cid])[0][0]
    r = act(w, q, "ACCEPT", file=file, note="Agreed by letter")
    e = seen(w, q)["events"][0]
    assert r["record"]["state"] == "ACCEPTED" and (e["event"], e["file_name"], e["note"], e["day"]) == ("ACCEPTED", "answer-21.txt", "Agreed by letter", "2026-07-10")
    # one invoice, also with two presses
    a, b = act(w, q, "CONVERT"), act(w, q, "CONVERT")
    assert (a["outcome"], b["outcome"], a["record"]["id"], a["record"]["state"]) == ("RECORDED", "UNCHANGED", b["record"]["id"], "DRAFT")
    s = seen(w, a["record"])
    assert (s["record"]["from_id"], s["record"]["title"], s["figures"]["total"], s["record"]["values"]["lines"]) == (q["id"], "Roof", "2,100.00", seen(w, q)["record"]["values"]["lines"])
    assert seen(w, q)["record"]["state"] == "CONVERTED" and [x["id"] for x in seen(w, q)["related"]] == [a["record"]["id"]]
    assert call(w, "sale_set", kind="QUOTE", id=q["id"], version_no=2, values={"title": "Later"})["code"] == "E-SALE-STATE"
    assert [count(w, t) for t in ("tfai_entry", "tfai_customer_invoice", "tfai_invoice_number")] == before  # a quote is no invoice and stands in no ledger


def test_an_answer_counts_for_the_version_the_customer_saw(sw):
    c = customer(sw, "Answered Once Ltd.")
    q = leave(sw, sale(sw, "QUOTE", customer=c["id"], lines=[row("Painting", "300.00")]))
    assert act(sw, q, "ACCEPT")["record"]["state"] == "ACCEPTED" and act(sw, q, "ACCEPT")["outcome"] == "UNCHANGED"
    assert web(sw, "sale_set", kind="QUOTE", id=q["id"], version_no=1, values={"lines": [row("Painting", "320.00")]})["record"]["state"] == "OPEN"
    assert act(sw, q, "DECLINE", note="Too late")["record"]["state"] == "DECLINED"
    r = call(sw, "sale_do", id=q["id"], action="CONVERT")
    assert (r["code"], r["state"], r["number"]) == ("E-SALE-STATE", "DECLINED", q["number"])


# 16.22
def test_a_quote_past_its_last_day_is_expired_and_counts_nowhere(sw):
    before = [count(sw, t) for t in ("tfai_entry", "tfai_customer_invoice")]
    c = customer(sw, "Twenty-two Days Ltd.")
    q = leave(sw, sale(sw, "QUOTE", customer=c["id"], date="2026-06-01", until="2026-07-10", lines=[row("Fence", "700.00")]))
    assert q["state"] == "OPEN"  # its last day still counts
    p = leave(sw, sale(sw, "QUOTE", customer=c["id"], date="2026-06-01", until="2026-07-09", lines=[row("Gate", "300.00")]))
    assert p["state"] == "EXPIRED" and [x["id"] for x in web(sw, "sale_list", kind="QUOTE", state="EXPIRED", q="twenty-two")["rows"]] == [p["id"]]
    assert [count(sw, t) for t in ("tfai_entry", "tfai_customer_invoice")] == before


# ---------------------------------------------------------------- 3. issuing (R-254)
# 16.24
def test_two_people_who_issue_at_once_make_one_number_and_one_entry(sw):
    c = customer(sw, "Twenty-four Doors Ltd.")
    d = invoice(sw, c, row("Two doors", "80.00"))
    before = [count(sw, t) for t in ("tfai_entry", "tfai_invoice_number", "tfai_customer_invoice")]
    p = ready(sw, d)
    with ThreadPoolExecutor(2) as pool:
        a, b = sorted(pool.map(lambda _: call(sw, "sale_do", **p), range(2)), key=lambda r: r.get("outcome") or "")
    assert (a["outcome"], b["outcome"], a["record"]["number"]) == ("RECORDED", "UNCHANGED", b["record"]["number"]), (a, b)
    assert b["by"] and b["at"]  # the second window says who issued it and when
    assert [count(sw, t) for t in ("tfai_entry", "tfai_invoice_number", "tfai_customer_invoice")] == [n + 1 for n in before]


def test_nobody_issues_something_else_than_they_saw(sw):
    c = customer(sw, "Seal and Sons Ltd.")
    d = invoice(sw, c, row("Seal", "80.00"))
    p = ready(sw, d)
    web(sw, "sale_set", kind="INVOICE", id=d["id"], version_no=1, values={"lines": [row("Seal", "90.00")]})
    r = call(sw, "sale_do", **p)
    assert (r["code"], r["version_no"]) == ("E-STATE-TRANSITION", 2)
    # the rate of the tax changes between the look at the page and the press
    levy = add(sw, "TAX", "Seal levy", short="SEAL", rates=[{"from": "2026-01-01", "rate": "0"}])
    web(sw, "sale_set", kind="INVOICE", id=d["id"], version_no=2, values={"lines": [row("Seal", "80.00", taxes=["HST_ON", levy["code"]])]})
    p = ready(sw, d)
    put(sw, "TAX", id=levy["id"], version_no=1, values={"rates": [{"from": "2026-01-01", "rate": "10"}]})
    r = call(sw, "sale_do", **p)
    assert (r["code"], r["next"]) == ("E-SALE-CHANGED", "CAD 98.40")  # 80.00 + 10.40 + 8.00
    assert seen(sw, d)["record"].get("number") is None and leave(sw, d)["total"] == "98.40"
    assert call(sw, "sale_set", kind="INVOICE", id=d["id"], version_no=4, values={"title": "Later"})["code"] == "E-SALE-STATE"
    assert call(sw, "sale_do", id=d["id"], action="DELETE")["code"] == "E-SALE-STATE"


# 16.25
def test_an_ai_prepares_and_a_person_issues(sw):
    inst, owner, cid = sw["inst"], sw["bk"].owner, sw["bk"].cid
    c = customer(sw, "Twenty-five Drafts Ltd.")
    r = inst.call(owner, "sale_set", company_id=cid, kind="INVOICE", values={"customer": c["id"], "lines": [row("Prepared", "40.00")]})
    assert r["ok"] and (r["record"]["state"], r["record"]["origin"]) == ("DRAFT", "AI"), r
    before = count(sw, "tfai_invoice_number")
    d = seen(sw, r["record"])
    assert d["versions"][0]["origin"] == "AI"
    for action in ("ISSUE", "DELETE", "COPY"):
        assert inst.call(owner, "sale_do", company_id=cid, id=r["record"]["id"], action=action, version_no=1, seal=d["seal"])["code"] == "E-USER-ACTION-REQUIRED", action
    assert count(sw, "tfai_invoice_number") == before and seen(sw, r["record"])["record"]["state"] == "DRAFT"
    q = leave(sw, sale(sw, "QUOTE", customer=c["id"], lines=[row("Offer", "40.00")]))
    assert inst.call(owner, "sale_set", company_id=cid, kind="QUOTE", id=q["id"], version_no=1, values={"title": "Changed"})["code"] == "E-USER-ACTION-REQUIRED"
    assert inst.call(owner, "sale_count", company_id=cid, kind="INVOICE", values={"customer": c["id"], "lines": [row("Counted", "10.00")]})["figures"]["total"] == "11.30"
    assert f"Invoice draft {r['record']['no']} prepared by the AI assistant." in json.dumps(web(sw, "log_list", limit=200))


# 16.26
def test_an_invoice_names_what_is_missing_and_takes_no_number(sw, plain):
    full = customer(sw, "Twenty-six Parts Ltd.")
    bare = add(sw, "CUSTOMER", "Without an address", currency="CAD", taxes=["HST_ON"])
    silent = customer(sw, "Without a tax Ltd.", taxes=[])
    before = [count(sw, t) for t in ("tfai_invoice_number", "tfai_entry")]

    def refused(w, d, want):
        s = seen(w, d)
        assert says(s["missing"]) == want and faults(call(w, "sale_do", **ready(w, d))) == want, s["missing"]

    refused(sw, invoice(sw, bare, row("Work", "10.00")), {"customer": "The customer has no address. Add street and city to the customer."})
    refused(sw, invoice(sw, full), {"lines": "Add at least one line."})
    refused(sw, invoice(sw, full, row("Free of charge", "0")), {"lines": "The total is 0.00. An invoice has a total above 0."})
    refused(sw, invoice(sw, silent, row("Work", "10.00")), {"taxes": "Choose the GST/HST of every line. 0 % and exempt are a choice too."})
    with registration(sw, **{"F-037": None}):
        refused(sw, invoice(sw, full, row("Work", "10.00")), {"company": "The invoice charges GST/HST, but the company settings hold no GST/HST number."})
    assert [count(sw, t) for t in ("tfai_invoice_number", "tfai_entry")] == before
    c = customer(plain, "Neighbour Ltd.", taxes=[])
    refused(plain, invoice(plain, c, row("Work", "10.00")), {"company": "The company has no address. Add it to the company settings."})


# 16.27
def test_the_day_of_an_invoice_lies_in_an_open_year_with_books_here(sw):
    c = customer(sw, "Twenty-seven Suns Ltd.")
    v = {"customer": c["id"], "lines": [row("Work", "10.00")]}
    assert check(sw, "INVOICE", **v, date="2026-08-19") == {"date": "This day is too far ahead. Choose a day up to 2026-08-10."}
    assert check(sw, "INVOICE", **v, date="2025-12-31") == {"date": "The books of 2025 are not kept here. Choose a day from 2026-01-01."}
    assert check(sw, "INVOICE", **v, date="2024-06-01") == {"date": "There is no fiscal year for this day. Choose a day from 2026-01-01."}
    lock(sw, "2025-01-01", "2025-12-31")
    try:
        assert check(sw, "INVOICE", **v, date="2025-12-31") == {"date": "The year 2025 is closed. Choose a day from 2026-01-01."}
    finally:
        lock(sw, "2025-01-01", "2025-12-31", act="UNLOCK")
    assert sale(sw, "INVOICE", **v, date="2026-08-10")["date"] == "2026-08-10"


# 16.28
def test_a_foreign_invoice_is_booked_at_the_rate_of_its_day_and_waits_without_one(sw):
    inst = sw["inst"]
    inst.bank_rates(("USD", "2026-07-10", "1.4"))
    c = customer(sw, "Twenty-eight States Inc.", currency="USD", taxes=["GST_ZERO"])
    d = invoice(sw, c, row("Export", "1000"))
    s = seen(sw, d)
    cad = s["figures"]["cad"]
    assert (s["figures"]["total"], cad["state"], D(cad["rate"]), cad["rate_date"], cad["source"], cad["total"]) == ("1,000.00", "OK", D("1.4"), "2026-07-10", "Bank of Canada", "1,400.00")
    r = leave(sw, d)
    s = seen(sw, r)
    assert r["number"].endswith("-USD") and (s["paper"]["sale"]["cad"]["total"], s["paper"]["sale"]["cad"]["day"]) == ("1,400.00", "July 10, 2026")
    assert entry(sw, s["entry_no"]) == [("Customers owe us", 140000, 0, None), ("Sales and services", 0, 140000, None)]
    assert inst.sql("SELECT l.foreign_minor, l.currency, l.rate, l.rate_source FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id WHERE e.company_id = %s AND e.entry_no = %s AND l.line_no = 1",
                    [sw["bk"].cid, s["entry_no"]]) == [(100000, "USD", D("1.4"), "BANK_OF_CANADA")]
    # no rate yet: the draft waits, and an own rate with its source lets it go
    e = invoice(sw, customer(sw, "Euro Buyer GmbH", currency="EUR", taxes=["GST_ZERO"]), row("Export", "200"))
    assert says(seen(sw, e)["missing"]) == {"rate": "There is no rate for this day. Enter one with its source."}
    inst.ok(sw["bk"].owner, "fx_rate_set", company_id=sw["bk"].cid, currency="EUR", day="2026-07-10", rate="1.6", reason="Rate agreed with the customer", source="Contract of 2026-07-01")
    s = seen(sw, leave(sw, e))
    assert entry(sw, s["entry_no"])[0][:2] == ("Customers owe us", 32000) and s["paper"]["sale"]["cad"]["source"] == "Own rate"
    # a day after today has no rate yet
    assert says(seen(sw, invoice(sw, c, row("Export", "10"), date="2026-07-20"))["missing"]) == {"date": "An invoice in USD cannot be dated after today, because its rate is not known yet."}


# 16.29
def test_a_credit_note_over_a_part_and_the_correction_of_the_rest(sw):
    inst, cid = sw["inst"], sw["bk"].cid
    c = customer(sw, "Twenty-nine Returns Ltd.")
    r = leave(sw, invoice(sw, c, row("Machine", "1000.00")))
    no = seen(sw, r)["entry_no"]
    assert r["total"] == "1,130.00"
    new = str(uuid.uuid4())
    a = act(sw, r, "CREDIT", amount="565.00", reason="Half came back", new_id=new)["record"]
    assert (a["id"], a["kind"], a["total"], a["from_id"]) == (new, "CREDIT_NOTE", "565.00", r["id"]) and a["number"].startswith("Tam-Y26-") and a["number"] != r["number"]
    assert act(sw, r, "CREDIT", amount="565.00", reason="Half came back", new_id=new)["outcome"] == "UNCHANGED"  # the same press twice
    s = seen(sw, a)
    assert taken(s["figures"]) == {"HST_ON": ("500.00", "65.00")} and s["paper"]["title"] == f"Credit note {a['number']}" and (s["paper"]["sale"]["of"]["number"], s["paper"]["sale"]["reason"]) == (r["number"], "Half came back")
    assert sorted(entry(sw, s["entry_no"])) == sorted([("Customers owe us", 0, 56500, None), ("Sales and services", 50000, 0, None), ("HST", 6500, 0, "HST_ON")])
    assert inst.sql("SELECT l.target_no, l.amount_minor FROM tfai_payment_link l JOIN tfai_entry e ON e.company_id = l.company_id AND e.id = l.entry_id WHERE l.company_id = %s AND e.entry_no = %s", [cid, s["entry_no"]]) == [(no, 56500)]
    assert inst.sql("SELECT total_minor, tax_minor FROM tfai_customer_invoice WHERE id = %s", [a["id"]]) == [(-56500, -6500)]
    for p, want in (({"amount": "600", "reason": "Too much"}, {"amount": "Only 565.00 of this invoice can still be credited."}), ({"amount": "565"}, {"reason": "Give a reason. It stands on the credit note."}),
                    ({"amount": "0", "reason": "Nothing"}, {"amount": "Enter an amount above 0.00."}), ({"amount": "1", "reason": "Early", "day": "2026-07-09"}, {"day": "The day is before the day of the invoice, 2026-07-10."})):
        assert faults(call(sw, "sale_do", id=r["id"], action="CREDIT", **p)) == want
    # the correction takes back what is left and gives a new draft with the same lines
    x = act(sw, r, "CORRECT", reason="Wrong machine")["record"]
    assert (x["kind"], x["state"], x["total"], x["from_id"]) == ("INVOICE", "DRAFT", "1,130.00", r["id"])
    s = seen(sw, r)
    assert (s["record"]["state"], s["record"]["credited"], s["record"]["open"], sorted(k["kind"] for k in s["related"])) == ("CREDITED", "1,130.00", "0.00", ["CREDIT_NOTE", "CREDIT_NOTE", "INVOICE"])
    b = act(sw, r, "CORRECT", reason="Wrong machine")
    assert (b["outcome"], b["record"]["id"]) == ("UNCHANGED", x["id"])
    assert inst.sql("SELECT tfai_entry_open(%s, %s, '9999-12-31')", [cid, no]) == [(0,)]
    assert call(sw, "sale_do", id=r["id"], action="CREDIT", amount="1", reason="Once more")["code"] == "E-SALE-STATE"


def test_a_whole_credit_mirrors_the_invoice_line_by_line(sw):
    c = customer(sw, "Mirror Glass Ltd.")
    r = leave(sw, invoice(sw, c, row("Glass", "100.00"), row("Frame", "50.00", tag="Workshop"), discount="10"))
    a = act(sw, r, "CREDIT", reason="Order cancelled")["record"]
    turned = [(n, k, d, t) for n, d, k, t in entry(sw, seen(sw, r)["entry_no"])]
    assert entry(sw, seen(sw, a)["entry_no"]) == turned and len(turned) == 6  # two tags, two parts of sales and of the discount
    p = seen(sw, a)["paper"]["sale"]
    assert [x["description"] for x in p["lines"]] == ["Glass", "Frame"] and [s["value"] for s in p["sums"]] == ["150.00", "-15.00", "17.55", "152.55"]


# ---------------------------------------------------------------- 4. the PDF (R-255)
class Agent:
    """The Drive agent of this company as the database sees it: it makes every folder it is told to make."""

    def __init__(self, w):
        inst, bk = w["inst"], w["bk"]
        self.w = {"inst": inst, "cred": sig.parse_code(register_agent(inst, "k4-sal", authority=False)), "binding": binding_of(inst)}
        self.now = NOW
        home, main = fid("home"), fid("main")
        bind(self.w, {"cid": bk.cid, "owner": bk.owner})
        for role in ("INBOX", "PROCESSED"):
            folder = fid(role.lower())
            q = inst.ok(bk.owner, "drive_root_request", company_id=bk.cid, root=role, folder_id=folder)
            r = self.say("agent_roots", {"report": {"company_id": bk.cid, "request_id": q["request_id"], "folder": {"mime_type": "application/vnd.google-apps.folder", "trashed": "false",
                         "shared_drive": "false", "parent_count": "1", "chain": [home, main, MY_DRIVE]}, "current_chains": current_chains(inst)}})
            assert r["state"] == "REGISTERED", r

    def say(self, method, body):
        return ok(ag(self.w, method, body, when=self.now))

    def order(self, name):
        """The order of this file, as the agent comes to it; the others are written on the way."""
        for _ in range(300):
            n = self.say("agent_desk_next", {})
            if n["folders"]:
                self.say("agent_desk_ack", {"folders": [{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")} for f in n["folders"]]})
            for d in n["notes"]:
                self.say("agent_desk_ack", {"notes": {"path": d["path"], "parent_id": d["parent_id"], "folder_id": d["doc_id"] or fid("doc"), "keys": [e["key"] for e in d["entries"]]}})
            if n["output"] and n["output"]["name"] == name:
                return n["output"]
            if n["output"]:
                self.write(n["output"])
        raise AssertionError(f"no order {name}")

    def write(self, o):
        files = [{"format": f, "file_id": fid("file"), "name": f"{o['name']}.{f.lower()}", "size_bytes": 900, "sha256": "ab" * 32, "folder_id": o["folder_id"]} for f in o["formats"]]
        return self.say("agent_desk_ack", {"output": {"output_id": o["output_id"], "spec_sha256": o["spec_sha256"], "totals": o["totals"], "files": files, "archived": []}})


# 16.23
def test_the_pdf_comes_later_from_the_fixed_content_and_never_takes_a_second_number(sw):
    inst, cid = sw["inst"], sw["bk"].cid
    c = customer(sw, "Twenty-three Pages Ltd.")
    r = leave(sw, invoice(sw, c, row("Pages", "23.00")))
    s = seen(sw, r)
    assert (s["output"]["state"], s["desk"]) == ("REQUESTED", "E-OUTPUT-NO-AGENT") and s["entry_no"]  # number and entry stand; only the file waits
    before = [count(sw, t) for t in ("tfai_entry", "tfai_invoice_number")]
    kept = s["paper"]
    k = Agent(sw)
    try:
        o = k.order(r["number"])
        spec = json.loads(o["spec"])
        assert (o["formats"], o["path"], spec["sale"], seen(sw, r).get("desk")) == (["PDF"], "50-Corp-Reports/2026/Invoices", kept["sale"], None)
        # the service fails three times: the page says so, and one press asks again for the same content
        for n in range(3):
            if n:
                k.now += timedelta(minutes=11)
                at(inst, k.now)
                o = k.order(r["number"])
            k.say("agent_desk_ack", {"output": {"output_id": o["output_id"], "code": "E-DESK-DRIVE"}})
        assert seen(sw, r)["output"]["state"] == "FAILED"
        assert (act(sw, r, "PAPER")["outcome"], act(sw, r, "PAPER")["outcome"], seen(sw, r)["output"]["state"]) == ("RECORDED", "UNCHANGED", "REQUESTED")
        o = k.order(r["number"])
        assert json.loads(o["spec"])["sale"] == kept["sale"] and k.write(o)["state"] == "WRITTEN"
        s = seen(sw, r)
        assert (s["output"]["state"], [f["name"] for f in s["output"]["files"]], s["paper"]) == ("WRITTEN", [f"{r['number']}.pdf"], kept)
        assert [count(sw, t) for t in ("tfai_entry", "tfai_invoice_number")] == before
        assert inst.sql("SELECT count(*) FROM tfai_invoice_number WHERE company_id = %s AND source_id = %s", [cid, r["id"]]) == [(1,)]
    finally:
        at(inst, NOW)


# 16.31
def test_nine_papers_carry_everything_an_invoice_needs(sw):
    web(sw, "catalog_logo_set", data=picture(300, 100))
    day = {"EN": "July 10, 2026", "ZH": "2026年7月10日", "ZHT": "2026年7月10日"}
    kept = []
    try:
        for layout in ("CLEAR", "FRAMED", "TWO_LANGUAGES"):
            now = look(sw, layout=layout, colour="1F4E79", footer=f"Footer {layout}")
            for language in ("EN", "ZH", "ZHT"):
                c = customer(sw, f"Papers {layout} {language}", language=language)
                r = leave(sw, invoice(sw, c, row("Work in July", "100.00")))
                p = seen(sw, r)["paper"]["sale"]
                assert (p["layout"], p["language"], p["number"], p["date"], p["terms"], p["footer"], p["colour"]) == (layout, language, r["number"], day[language], 30, f"Footer {layout}", "1F4E79")
                assert (p["company"]["name"], p["company"]["lines"], p["company"]["gst"]) == ("CO-INV Synthetic", ["100 Synthetic Street", "Toronto ON M5V 1A1"], sw["gst"])
                assert (p["customer"], p["lines"][0]["description"], p["logo"]["version_no"]) == ({"name": c["name"], "lines": ["1 Front Street", "Toronto ON M5V 1A1"]}, "Work in July", 1)
                assert [(s["key"], s["value"]) for s in p["sums"]] == [("SUBTOTAL", "100.00"), ("TAX", "13.00"), ("TOTAL", "113.00")] and p["due"].startswith("August 9" if language == "EN" else "2026年8月9日")
                kept.append((r, p, c))
        assert faults(call(sw, "catalog_set", kind="LOOK", version_no=now["version_no"], values={"colour": "FFE680"})) == {"colour": "This colour is too light to read on white paper."}
        # an issued paper keeps its look, its logo and the name and address of that day
        look(sw, layout="CLEAR", colour="7A1F1F")
        web(sw, "catalog_logo_set", data=picture(200, 100))
        r, p, c = kept[0]
        put(sw, "CUSTOMER", id=c["id"], version_no=1, values={**HOME, "name": "Papers under a new name", "bill_line1": "2 Back Street"})
        assert seen(sw, r)["paper"]["sale"] == p and web(sw, "catalog_logo", version_no=1)["width"] == 300 and web(sw, "catalog_logo")["width"] == 200
    finally:
        web(sw, "catalog_logo_set", remove=True)


# ---------------------------------------------------------------- 5. recurring invoices (R-256)
def due(w, day):
    at(w["inst"], datetime.fromisoformat(day + "T15:00:00+00:00"))
    w["inst"].sql("SELECT tfai_sale_due()")
    return plan_days(w)


def plan_days(w):
    return sorted(r["plan_day"] for r in web(w, "sale_list", kind="INVOICE", state="DRAFT")["rows"] if r.get("plan_day"))


# 16.30
def test_a_monthly_plan_from_the_31st_misses_no_month_and_doubles_none(plain):
    w = plain
    c = customer(w, "Thirty Months Ltd.", taxes=[])
    given = count(w, "tfai_invoice_number")
    try:
        at(w["inst"], datetime(2026, 1, 20, 15, tzinfo=timezone.utc))
        assert check(w, "PLAN", customer=c["id"], lines=[row("Hosting", "50.00")], first="2026-01-19") == {"first": "The first day is today or later."}
        p = leave(w, sale(w, "PLAN", customer=c["id"], lines=[row("Hosting", "50.00")], first="2026-01-31"))
        assert (p["state"], p["next_day"], p["every"], p["unit"], plan_days(w)) == ("ACTIVE", "2026-01-31", 1, "MONTH", [])
        assert due(w, "2026-01-30") == [] and due(w, "2026-01-31") == ["2026-01-31"] and due(w, "2026-02-27") == ["2026-01-31"]
        # the service stood still from 27 February to 5 April
        want = ["2026-01-31", "2026-02-28", "2026-03-31"]
        assert due(w, "2026-04-05") == want and due(w, "2026-04-05") == want
        assert count(w, "tfai_invoice_number") == given  # drafts only: a person issues them
        assert w["inst"].sql("SELECT tfai_home_waits(%s)", [w["bk"].cid])[0][0]["sale_drafts"] == 3
        assert f"Recurring invoice draft {p['no']}: 2 invoice drafts prepared." in json.dumps(web(w, "log_list", limit=200))
        # a deleted draft does not come back
        d = next(r for r in web(w, "sale_list", kind="INVOICE", state="DRAFT")["rows"] if r.get("plan_day") == "2026-02-28")
        assert (d["origin"], act(w, d, "DELETE")["outcome"], act(w, d, "DELETE")["outcome"]) == ("PLAN", "DELETED", "UNCHANGED") and due(w, "2026-04-05") == ["2026-01-31", "2026-03-31"]
        assert check(w, "PLAN") == {"customer": "Choose a customer."}
        assert faults(call(w, "sale_set", kind="PLAN", id=p["id"], version_no=1, values={"first": "2026-05-01"})) == {"first": "The first day of a plan that was started stays as it is."}
        # days during a pause are left out
        assert (act(w, p, "PAUSE")["record"]["state"], act(w, p, "PAUSE")["outcome"]) == ("PAUSED", "UNCHANGED") and due(w, "2026-06-10") == ["2026-01-31", "2026-03-31"]
        r = act(w, p, "RESUME")["record"]
        assert (r["state"], r["next_day"], plan_days(w)) == ("ACTIVE", "2026-06-30", ["2026-01-31", "2026-03-31"])
        assert due(w, "2026-06-30")[-1] == "2026-06-30" and act(w, p, "END")["record"]["state"] == "ENDED"
        assert due(w, "2026-07-31")[-1] == "2026-06-30" and call(w, "sale_do", id=p["id"], action="RESUME")["code"] == "E-SALE-STATE"
        assert [e["event"] for e in seen(w, p)["events"]] == ["ENDED", "RESUMED", "PAUSED", "STARTED"]
    finally:
        at(w["inst"], NOW)


def test_a_plan_ends_after_its_number_of_invoices(plain):
    w = plain
    c = customer(w, "Counted Weeks Ltd.", taxes=[])
    before = plan_days(w)
    new = lambda: [d for d in plan_days(w) if d not in before]
    try:
        p = leave(w, sale(w, "PLAN", customer=c["id"], lines=[row("Cleaning", "20.00")], unit="WEEK", every="1", first="2026-07-10", end_kind="COUNT", end_count="2"))
        assert (new(), p["next_day"]) == (["2026-07-10"], "2026-07-17")  # its first day is today: the draft is there at once
        due(w, "2026-07-24")
        assert (new(), seen(w, p)["record"]["state"]) == (["2026-07-10", "2026-07-17"], "ENDED")
    finally:
        at(w["inst"], NOW)


def test_a_company_with_its_books_elsewhere_keeps_quotes_but_makes_no_invoices(sw):
    w = {"inst": sw["inst"], "bk": Books(sw["inst"], "SLW")}
    c = customer(w, "Wave Friend Ltd.", taxes=[])
    v = {"customer": c["id"], "lines": [row("Work", "10.00")]}
    assert "The books of 2026 are not kept here." in check(w, "INVOICE", **v)["date"]
    p = sale(w, "PLAN", **v)
    s = seen(w, p)
    assert s["own_books"] is False and says(s["missing"]) == {"first": "The books of this company are not kept here."}
    r = call(w, "sale_do", **ready(w, p))
    assert (r["code"], r["reason"]) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS") and leave(w, sale(w, "QUOTE", **v))["state"] == "OPEN"


# ---------------------------------------------------------------- 6. the list, the mail, the reminders (R-255)
def test_the_list_adds_up_what_is_owed_and_finds_by_any_word(sw):
    w = {"inst": sw["inst"], "bk": sw["bk"]}
    before = web(w, "sale_list", kind="INVOICE")
    c = customer(w, "List Lantern Ltd.")
    late = leave(w, invoice(w, c, row("Old work", "100.00"), date="2026-05-01", terms="30", reference="PO-7781"))
    soon = leave(w, invoice(w, c, row("New work", "200.00"), terms="30"))
    far = leave(w, invoice(w, c, row("Long work", "300.00"), terms="90"))
    invoice(w, c, row("A draft", "50.00"))
    r = web(w, "sale_list", kind="INVOICE")
    money = lambda k: D(r["sums"][k].replace(",", "")) - D(before["sums"][k].replace(",", ""))
    assert {k: money(k) for k in ("unpaid", "overdue", "due_soon", "gst")} == {"unpaid": D("678.00"), "overdue": D("113.00"), "due_soon": D("226.00"), "gst": D("78.00")}
    assert [(x["id"], x["state"], x["end"]) for x in web(w, "sale_list", kind="INVOICE", state="OVERDUE", q="lantern")["rows"]] == [(late["id"], "OVERDUE", "2026-05-31")]
    for q, n in (("lantern", 4), ("po-7781", 1), ("226.00", None), (soon["number"].lower(), 1), ("no such word", 0)):
        rows = web(w, "sale_list", kind="INVOICE", q=q)
        assert rows["count"] == (n if n is not None else rows["count"]) and (n is not None or soon["id"] in [x["id"] for x in rows["rows"]]), q
    rows = web(w, "sale_list", kind="INVOICE", q="lantern")["rows"]
    assert rows[0]["state"] == "DRAFT" and [x["id"] for x in rows[1:]] == [far["id"], soon["id"], late["id"]]  # drafts first, then the newest day
    assert r["states"]["DRAFT"] == before["states"].get("DRAFT", 0) + 1 and r["all"] == before["all"] + 4
    assert call(w, "sale_list", kind="INVOICE", state="LOST")["code"] == "E-INPUT" and call(w, "sale_list", kind="BILL")["code"] == "E-INPUT" and call(w, "sale_list", kind="INVOICE", q="x" * 121)["code"] == "E-INPUT"


def test_the_list_shows_fifty_at_a_time(sw):
    w = {"inst": sw["inst"], "bk": Books(sw["inst"], "SLF")}
    c = customer(w, "Fifty Offers Ltd.", taxes=[])
    for n in range(53):
        sale(w, "QUOTE", customer=c["id"], title=f"Offer {n:02}", lines=[row("Work", "10.00")])
    a, b = web(w, "sale_list", kind="QUOTE"), web(w, "sale_list", kind="QUOTE", offset=50)
    assert (a["count"], len(a["rows"]), len(b["rows"]), b["offset"]) == (53, 50, 3, 50) and len({x["id"] for x in a["rows"] + b["rows"]}) == 53


# 16.32, the text; who sees it follows in the next test
def test_the_mail_is_written_in_the_language_of_the_customer(sw):
    e = customer(sw, "Mail in English Ltd.", email="buyer@synthetic.invalid", contact="Robin Synthetic")
    z = customer(sw, "Mail in Chinese Ltd.", email="maijia@synthetic.invalid", language="ZH")
    a = leave(sw, invoice(sw, e, row("Work", "100.00")))
    m = seen(sw, a)["mail"]
    assert m == {"to": "buyer@synthetic.invalid", "subject": f"Invoice {a['number']} from CO-INV Synthetic",
                 "body": f"Dear Robin Synthetic,\n\nPlease find attached our invoice {a['number']} of July 10, 2026 over CAD 113.00. It is due on August 9, 2026.\n\nThank you for your business.\n\nKind regards,\nCO-INV Synthetic"}
    b = leave(sw, invoice(sw, z, row("工作", "100.00")))
    m = seen(sw, b)["mail"]
    assert (m["to"], m["subject"]) == ("maijia@synthetic.invalid", f"CO-INV Synthetic 发票 {b['number']}") and "总额 CAD 113.00，付款期限为 2026年8月9日" in m["body"]
    n = seen(sw, act(sw, a, "CREDIT", reason="Order cancelled")["record"])["mail"]
    assert n["subject"].startswith("Credit note Tam-Y26-") and "{" not in m["body"] + n["body"]
    # "sent" is a mark with its day and changes nothing else
    r = act(sw, b, "SENT")
    assert (r["outcome"], r["record"]["sent_on"], r["record"]["state"], act(sw, b, "SENT")["outcome"]) == ("RECORDED", "2026-07-10", "ISSUED", "UNCHANGED")
    assert faults(call(sw, "sale_do", id=b["id"], action="SENT", day="2026-07-11")) == {"day": "The day is today or earlier."}


def test_a_reminder_stands_on_home_until_it_is_written_and_comes_with_the_next_step(sw):
    look(sw, remind=[-3, 7])
    c = customer(sw, "Reminded Ltd.", email="late@synthetic.invalid")
    waits = lambda: sw["inst"].sql("SELECT tfai_home_waits(%s)", [sw["bk"].cid])[0][0].get("sale_reminders") or 0
    r = leave(sw, invoice(sw, c, row("Work", "100.00"), terms="10"))  # due on 20 July
    try:
        base = waits()
        assert "due" not in seen(sw, r)["remind"]
        at(sw["inst"], datetime(2026, 7, 17, 15, tzinfo=timezone.utc))
        s = seen(sw, r)
        assert s["remind"]["due"] == "2026-07-17" and s["remind"]["mail"]["subject"] == f"Reminder: invoice {r['number']}" and "CAD 113.00 is open" in s["remind"]["mail"]["body"]
        assert waits() == base + 1 and r["id"] in [x["id"] for x in web(sw, "sale_list", kind="INVOICE", state="REMIND")["rows"]]
        assert act(sw, r, "REMIND")["outcome"] == "RECORDED" and act(sw, r, "REMIND")["outcome"] == "UNCHANGED" and waits() == base and "due" not in seen(sw, r)["remind"]
        at(sw["inst"], datetime(2026, 7, 27, 15, tzinfo=timezone.utc))
        assert (seen(sw, r)["record"]["state"], seen(sw, r)["remind"]["due"]) == ("OVERDUE", "2026-07-27")
        act(sw, r, "CREDIT", reason="Order cancelled")
        assert "remind" not in seen(sw, r) and call(sw, "sale_do", id=r["id"], action="REMIND")["code"] == "E-SALE-STATE"
    finally:
        at(sw["inst"], NOW)


# ---------------------------------------------------------------- 7. every field (F-479 to F-493, F-506, F-518)
def test_every_field_says_what_is_wrong(sw):
    c = customer(sw, "Fields and Sons Ltd.")
    usd = add(sw, "PRODUCT", "Priced in dollars", price="5.00", currency="USD", income_account=income(sw))["id"]
    line = lambda **x: {"customer": c["id"], "lines": [{"description": "Work", "price": "10.00", **x}]}
    one = lambda field, text: {f"lines_1_{field}": text}
    base = line()
    for kind, values, want in (
            ("INVOICE", {**base, "customer": ""}, {"customer": "Choose a customer."}),
            ("INVOICE", {**base, "customer": "somebody"}, {"customer": "Choose a customer."}),
            ("INVOICE", {**base, "date": "10 July"}, {"date": "Enter a day in the form 2026-07-15."}),
            ("INVOICE", {**base, "due": "2026-07-09"}, {"due": "The due date is before the invoice date."}),
            ("INVOICE", {**base, "due": "2027-07-11"}, {"due": "The due date is at most 365 days after the invoice date."}),
            ("QUOTE", {**base, "until": "2026-07-09"}, {"until": "The quote would end before it begins."}),
            ("QUOTE", {**base, "deposit": "11.31"}, {"deposit": "The deposit is higher than the total."}),
            ("INVOICE", {**base, "title": "x" * 61}, {"title": "At most 60 characters; 61 were typed."}),
            ("INVOICE", {**base, "discount": "101"}, {"discount": "Enter a percentage from 0 to 100."}),
            ("INVOICE", {**base, "discount": "10.01", "discount_kind": "AMOUNT"}, {"discount": "The discount is higher than the subtotal."}),
            ("INVOICE", {**base, "discount": "1.005", "discount_kind": "AMOUNT"}, {"discount": "An amount in CAD has at most 2 decimals."}),
            ("INVOICE", {**base, "files": [str(uuid.uuid4())]}, {"files": "Choose a file of the list."}),
            ("INVOICE", line(description="", price="10.00"), one("description", "Describe what is sold. The CRA asks for it from $500 on.")),
            ("INVOICE", line(price=""), one("price", "Enter a price. 0.00 is possible.")),
            ("INVOICE", line(price="-1"), one("price", "The price is not below 0. Use the discount.")),
            ("INVOICE", line(quantity="0"), one("quantity", "The quantity is above 0. For money back use a credit note.")),
            ("INVOICE", line(quantity="1.00001"), one("quantity", "The quantity has at most 4 decimals.")),
            ("INVOICE", line(quantity="many"), one("quantity", "Enter a quantity, for example 1.5.")),
            ("INVOICE", line(price="999999999", quantity="2"), one("price", "The amount of a line is at most 999,999,999.99.")),
            ("INVOICE", line(product=str(uuid.uuid4())), one("product", "Choose a product of the list.")),
            ("INVOICE", {"customer": c["id"], "lines": [{"product": usd}]}, one("price", "The price of this product is in USD. Enter the price in CAD.")),
            ("INVOICE", line(taxes=["HST_ON", "GST"]), one("taxes", "Choose only one rate of the GST/HST.")),
            ("INVOICE", line(taxes=["T99999"]), one("taxes", "There is no such tax: T99999")),
            ("INVOICE", line(account=str(uuid.uuid4())), one("account", "Choose an income account.")),
            ("PLAN", {**base, "end_kind": "DAY"}, {"end_day": "Enter the last day."}),
            ("PLAN", {**base, "end_kind": "DAY", "end_day": "2026-07-09"}, {"end_day": "The plan would end before its first invoice."}),
            ("PLAN", {**base, "every": "0"}, {"every": "Enter a number from 1 to 999."})):
        assert check(sw, kind, **values) == want, (kind, values)
    # the same check without recording, and every fault at once
    r = web(sw, "sale_count", kind="INVOICE", values={**line(price="x", quantity="0"), "discount": "101"})
    assert set(says(r["faults"])) == {"lines_1_price", "lines_1_quantity", "discount"} and all(f["rule"].startswith("F-4") for f in r["faults"])
    r = call(sw, "sale_set", kind="INVOICE", values={"colour": "red"})
    assert (r["code"], r["field"]) == ("E-INPUT", "colour") and "lines" in r["allowed"]
    assert call(sw, "sale_set", kind="CREDIT_NOTE", values=base)["code"] == "E-INPUT" and call(sw, "sale_do", id=str(uuid.uuid4()), action="PAY")["code"] == "E-INPUT"


def test_numbers_may_be_typed_as_people_type_them_and_an_empty_line_falls_away(sw):
    c = customer(sw, "Typed Numbers Ltd.")
    r = invoice(sw, c, row("First", "$1,234.50"), {"description": "", "price": ""}, row("Second", "10", quantity="1.5"), discount="10 %")
    s = seen(sw, r)
    assert [x["description"] for x in s["record"]["values"]["lines"]] == ["First", "Second"] and s["figures"]["subtotal"] == "1,249.50" and s["figures"]["discount"] == "124.95"
    assert web(sw, "sale_set", kind="INVOICE", id=r["id"], version_no=1, values={"discount": "10"})["outcome"] == "UNCHANGED"  # the same content makes no version


def test_the_same_press_twice_makes_one_draft_and_a_copy_is_a_new_one(sw):
    c = customer(sw, "Pressed Twice Ltd.")
    new, again = str(uuid.uuid4()), str(uuid.uuid4())
    v = {"customer": c["id"], "lines": [row("Work", "10.00")]}
    a, b = (web(sw, "sale_set", kind="INVOICE", new_id=new, values=v) for _ in range(2))
    assert (a["outcome"], b["outcome"], a["record"]["id"], b["record"]["id"]) == ("RECORDED", "UNCHANGED", new, new)
    r = leave(sw, a["record"])
    x, y = (act(sw, r, "COPY", new_id=again) for _ in range(2))
    assert (x["outcome"], y["outcome"], x["record"]["id"], x["record"]["state"], x["record"]["total"]) == ("RECORDED", "UNCHANGED", again, "DRAFT", "11.30") and "from_id" not in x["record"]


# ---------------------------------------------------------------- 8. beside the invoices from files
def test_an_invoice_made_here_stands_with_the_income_invoices_and_needs_no_review(sw):
    c = customer(sw, "Beside the Files Ltd.")
    r = leave(sw, invoice(sw, c, row("Work", "100.00")))
    d = [x for x in web(sw, "invoice_documents", side="INCOME", fiscal_year=2026)["documents"] if x.get("source_id") == r["id"]]
    assert len(d) == 1 and (d[0]["number"], d[0]["made"]) == (r["number"], True), d
    assert sw["inst"].sql("SELECT tfai_invoice_state(%s, %s)", [sw["bk"].cid, r["id"]]) == [("ACCEPTED",)]


# ---------------------------------------------------------------- 9. who may do what (section 16 of the design)
# 16.32
def test_a_user_of_a_cpa_makes_invoices_but_gets_no_mail_and_no_other_company(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "slp")
    c = by(w, "uma", "catalog_set", "K1", kind="CUSTOMER", values={"name": "Maple Stone Ltd.", **{k: v for k, v in HOME.items() if k != "taxes"}, "email": "maple@synthetic.invalid"})
    assert c["ok"], c
    v = {"customer": c["record"]["id"], "lines": [row("Work", "10.00")]}
    q = by(w, "uma", "sale_set", "K1", kind="QUOTE", values=v)
    assert q["ok"], q
    s = by(w, "uma", "sale_list", "K1", kind="QUOTE", id=q["record"]["id"])
    r = by(w, "uma", "sale_do", "K1", id=q["record"]["id"], action="OPEN", version_no=1, seal=s["seal"])
    assert r["ok"] and re.fullmatch(r"Q-Y\d\d-0001", r["record"]["number"]), r
    a, b = (by(w, who, "sale_list", "K1", kind="QUOTE", id=q["record"]["id"]) for who in ("uma", "ada"))
    assert (a["may"], "mail" in a, b["may"], b["mail"]["to"]) == (False, False, True, "maple@synthetic.invalid")
    d = by(w, "uma", "sale_do", "K1", id=q["record"]["id"], action="CONVERT")
    assert d["ok"] and d["record"]["state"] == "DRAFT", d
    # the user may press "Issue" too; here the books are kept in Wave, and that is what the answer says
    r = by(w, "uma", "sale_do", "K1", id=d["record"]["id"], action="ISSUE", version_no=1, seal="x")
    assert r["code"] == "E-FIELDS" and "date" in {f["field"] for f in r["faults"]}, r
    for who, co in (("uri", "K1"), ("uma", "K2")):
        for tool, p in (("sale_list", {"kind": "QUOTE"}), ("sale_count", {"kind": "QUOTE", "values": v}), ("sale_set", {"kind": "QUOTE", "values": v}), ("sale_do", {"id": q["record"]["id"], "action": "DELETE"})):
            assert by(w, who, tool, co, **p)["code"] == "E-NOT-FOUND", (who, tool)
    assert by(w, "ada", "sale_list", "K2", kind="QUOTE", id=q["record"]["id"])["code"] == "E-NOT-FOUND" and by(w, "ada", "sale_set", "K2", kind="QUOTE", values=v)["code"] == "E-FIELDS"  # a customer of K1 is no customer of K2
