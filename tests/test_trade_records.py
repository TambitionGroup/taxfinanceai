# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: customers, suppliers, products and services, sales taxes, and the look and texts of the papers for customers (banking 0068,
trade_run.sql; R-250, R-251; criteria 16.13 to 16.15 and the parts of 16.16 to 16.18 that need no invoice yet; field rules F-468 to F-478, F-494,
F-495, F-513). A form, a CSV file and an AI assistant pass the same check. The pages have their tests in worker/test/trade.test.mjs. Every name, address,
number and amount is made up; every expected value is worked out here by hand."""
import base64
import csv
import io
import json
import struct
import time
import zlib
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import datetime, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .platform_world import platform
from .test_invoice_review import another
from .test_rights import ai, by
from .test_wp02_intake import at
from .test_wp13_invoices import buy, sell, web
from .test_wp15_registers import made

NOW = datetime(2026, 7, 10, 15, tzinfo=timezone.utc)
SIN = "046 454 286"  # fictitious: numbers that start with 0 are never issued


def call(w, tool, **p):
    return w["inst"].web_call(w["bk"].owner, tool, company_id=w["bk"].cid, **p)


def put(w, kind, **p):
    """One record saved, archived or deleted; its answer."""
    r = call(w, "catalog_set", kind=kind, **p)
    assert r.get("ok") is True, r
    return r


def add(w, kind, name, **values):
    return put(w, kind, values={"name": name, **values})["record"]


def faults(r):
    assert (r.get("ok"), r.get("code")) == (False, "E-FIELDS"), r
    return {f["field"]: f["says"] for f in r["faults"]}


def check(w, kind, **values):
    """What the one check of the forms, the files and the AI makes of these values: (what is kept, {field: fault})."""
    content, wrong = w["inst"].sql("SELECT content, faults FROM tfai_trade_check(%s, %s, NULL, NULL, %s::jsonb)", [w["bk"].cid, kind, json.dumps(values)])[0]
    return content, {f["field"]: f["says"] for f in wrong}


def lst(w, kind, **p):
    return web(w, "catalog_list", kind=kind, **p)


def one(w, r):
    """The record as its page reads it."""
    return lst(w, r["kind"], id=r["id"])


@pytest.fixture(scope="module")
def tw(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "trd", ledger=False)
    at(w["inst"], NOW)
    return w


@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    return platform(tmp_path_factory, "trp")


# ---------------------------------------------------------------- 1. every field with its check
PARTY = [
    ("name", "  Maple \t Stone  Ltd. ", "Maple Stone Ltd."),
    ("name", "x" * 120, "x" * 120),
    ("name", "x" * 121, "!At most 120 characters; 121 were typed."),
    ("name", "", "!Enter a name."),
    ("name", f"Pat {SIN}", "!A social insurance number does not belong here."),
    ("email", "Pat@Company.ca", "Pat@Company.ca"),
    ("email", "name@", "!This is not an e-mail address. It has the form name@domain."),
    ("phone", "(416) 555-0100 ext. 12", "(416) 555-0100 ext. 12"),
    ("phone", "+44 20 7946 0000", "+44 20 7946 0000"),
    ("phone", "555-010", "!A phone number has 7 to 15 digits."),
    ("phone_2", "call me", "!A phone number has 7 to 15 digits."),
    ("website", "https://www.company.ca/shop?a=1", "https://www.company.ca/shop?a=1"),
    ("website", "www.company.ca", "!The address begins with https://"),
    ("website", "https://company", "!This is not a web address. Example: www.company.ca, with https:// in front"),
    ("currency", "usd", "USD"),
    ("currency", "XXX", "!Choose a currency of the list."),
    ("terms", "30", 30),
    ("terms", 0, 0),
    ("terms", "366", "!Enter 0 to 365 days."),
    ("terms", "-1", "!Enter 0 to 365 days."),
    ("taxes", ["HST_ON"], ["HST_ON"]),
    ("taxes", ["HST_ON", "GST"], "!Choose only one rate of the GST/HST."),
    ("taxes", ["T99"], "!There is no such tax: T99"),
    ("taxes", "HST_ON", "!A list is expected."),
    ("note", "Card 4111 1111 1111 1111 on file", "Card ****1111 on file"),
    ("note", "x" * 1001, "!At most 1000 characters; 1001 were typed."),
    ("account", "00000000-0000-4000-8000-000000000000", "!Accounts can be chosen when the company keeps its books here."),
]
ONLY = {
    "CUSTOMER": [("language", "zh", "ZH"), ("language", "FR", "!Choose an entry of the list."), ("ship_note", "Back door", "Back door"), ("ship_note", "x" * 201, "!At most 200 characters; 201 were typed.")],
    "SUPPLIER": [("gst_number", "123456782 rt 0001", "123456782RT0001"), ("gst_number", "123456782", "!This is not a GST/HST number. Example: 123456782RT0001"), ("account_number", "AC-7", "AC-7"),
                 ("account_number", "7" * 41, "!At most 40 characters; 41 were typed.")],
}
PRODUCT = [
    ("price", "1,250", "1250.00"), ("price", "$80", "80.00"), ("price", "0", "0.00"), ("price", "12.3456", "12.3456"), ("price", "7.5000", "7.50"), ("price", 80, "80.00"),
    ("price", "1.23456", "!The price has at most 4 decimals."), ("price", "1,2", "!Enter a price from 0.00 to 999,999,999.99."), ("price", "-1", "!Enter a price from 0.00 to 999,999,999.99."),
    ("price", "1234567890", "!Enter a price from 0.00 to 999,999,999.99."), ("price", "", "!Enter a price. 0.00 is possible."),
    ("description", "Two\r\nlines", "Two\nlines"), ("description", "x" * 501, "!At most 500 characters; 501 were typed."), ("unit", "hour", "hour"), ("unit", "x" * 21, "!At most 20 characters; 21 were typed."),
]
LOOK = [
    ("layout", "framed", "FRAMED"), ("layout", "WAVY", "!Choose an entry of the list."), ("colour", "#1f4e79", "1F4E79"), ("colour", "12345", "!A colour has six characters from 0 to 9 and A to F. Example: 1F4E79"),
    ("colour", "FFFF00", "!This colour is too light to read on white paper."), ("colour", "767676", "767676"), ("colour", "777777", "!This colour is too light to read on white paper."),
    ("title_quote", "Offer", "Offer"), ("title_invoice", "x" * 61, "!At most 60 characters; 61 were typed."), ("column_item", "Work", "Work"), ("column_quantity", "Hours", "Hours"), ("column_price", "Rate", "Rate"),
    ("column_amount", "x" * 31, "!At most 30 characters; 31 were typed."), ("hide", ["UNIT", "PRICE"], ["PRICE", "UNIT"]), ("hide", ["NAME"], "!Choose an entry of the list."), ("notes", "Thank you", "Thank you"),
    ("footer", "x" * 501, "!At most 500 characters; 501 were typed."), ("remind", ["7", "-7", "0", "7"], [-7, 0, 7]), ("remind", ["181"], "!Enter at most six numbers of days from -60 to 180, with commas between them."),
    ("remind", ["1", "2", "3", "4", "5", "6", "7"], "!Enter at most six numbers of days from -60 to 180, with commas between them."),
]


# 16.13
def test_every_field_says_what_is_wrong_with_it(tw):
    wrong = []
    for kinds, base, cases in ((("CUSTOMER", "SUPPLIER"), {"name": "Maple Stone Ltd."}, PARTY), (("CUSTOMER",), {"name": "Maple Stone Ltd."}, ONLY["CUSTOMER"]), (("SUPPLIER",), {"name": "Maple Stone Ltd."}, ONLY["SUPPLIER"]),
                               (("PRODUCT",), {"name": "Design work", "price": "1.00"}, PRODUCT), (("LOOK",), {}, LOOK)):
        for kind in kinds:
            for field, given, want in cases:
                content, bad = check(tw, kind, **{**base, field: given})
                got = "!" + bad[field] if field in bad else content.get(field)
                if got != want or len(bad) != (1 if field in bad else 0):
                    wrong.append((kind, field, given if len(str(given)) < 60 else len(given), got, bad))
    assert not wrong, wrong


# 16.13
def test_a_form_with_three_faults_names_all_three_and_records_nothing(tw):
    before = lst(tw, "CUSTOMER")["active"]
    r = call(tw, "catalog_set", kind="CUSTOMER", values={"name": "", "email": "name@", "bill_line1": "1 Front Street", "bill_province": "ON", "bill_postal": "M5V"})
    assert faults(r) == {"name": "Enter a name.", "email": "This is not an e-mail address. It has the form name@domain.", "bill_postal": "The postal code has the form A1A 1A1."}
    assert lst(tw, "CUSTOMER")["active"] == before
    # a field that no form has is a fault of the program that sent it
    r = call(tw, "catalog_set", kind="CUSTOMER", values={"name": "Maple Stone Ltd.", "price": "1.00"})
    assert (r["code"], r["field"]) == ("E-INPUT", "price")


def test_an_address_in_canada_needs_its_province_and_postal_code(tw):
    c, bad = check(tw, "CUSTOMER", name="A", bill_line1="1 Front Street", bill_province="ontario", bill_postal="m5v1a1", ship_city="Montréal", ship_province="Québec", ship_postal="H2Y-1C6")
    assert bad == {} and (c["bill_country"], c["bill_province"], c["bill_postal"], c["ship_country"], c["ship_province"], c["ship_postal"]) == ("CA", "ON", "M5V 1A1", "CA", "QC", "H2Y 1C6")
    assert check(tw, "CUSTOMER", name="A", bill_city="Toronto")[1] == {"bill_province": "Choose the province or territory.", "bill_postal": "The postal code has the form A1A 1A1."}
    assert check(tw, "CUSTOMER", name="A", bill_city="Toronto", bill_province="ON", bill_postal="D1A 1A1")[1] == {"bill_postal": "The postal code has the form A1A 1A1."}  # no code begins with D
    c, bad = check(tw, "SUPPLIER", name="A", bill_line1="5 Main Street", bill_province="NY", bill_postal="10001", bill_country="usa")
    assert bad == {} and (c["bill_country"], c["bill_province"], c["bill_postal"]) == ("US", "NY", "10001")
    assert check(tw, "SUPPLIER", name="A", bill_line1="5 Main Street", bill_country="Atlantis")[1] == {"bill_country": "Choose a country of the list."}
    assert check(tw, "CUSTOMER", name="A", bill_country="CA") == ({"name": "A", "currency": "CAD"}, {})  # a country alone is no address


def test_further_contacts_of_a_customer(tw):
    c, bad = check(tw, "CUSTOMER", name="A", contacts=[{"name": "Pat Example", "email": "pat@company.ca", "phone": "416 555 0101"}, {"name": "", "email": "", "phone": ""}, {"name": "Sam Example"}])
    assert bad == {} and c["contacts"] == [{"name": "Pat Example", "email": "pat@company.ca", "phone": "416 555 0101"}, {"name": "Sam Example"}]
    assert check(tw, "CUSTOMER", name="A", contacts=[{"name": "Pat Example", "email": "pat@"}, {"phone": "416 555 0101"}])[1] == {
        "contacts_1_email": "This is not an e-mail address. It has the form name@domain.", "contacts_2_name": "Enter a name."}
    assert check(tw, "CUSTOMER", name="A", contacts=[{"name": f"Contact {n}"} for n in range(11)])[1] == {"contacts": "At most 10 contacts."}


# ---------------------------------------------------------------- 2. a record with its versions
FULL = {"name": "Harbour Works Inc.", "contact": "Pat Example", "email": "pat@company.ca", "phone": "416 555 0100", "phone_2": "416 555 0101", "website": "https://www.company.ca", "contacts": [{"name": "Sam Example"}],
        "bill_line1": "1 Front Street", "bill_line2": "Suite 2", "bill_city": "Toronto", "bill_province": "ON", "bill_postal": "M5V 1A1", "bill_country": "CA", "ship_name": "Dock 4", "ship_line1": "9 Quay Road", "ship_line2": "Gate B",
        "ship_city": "Halifax", "ship_province": "NS", "ship_postal": "B3H 1A1", "ship_country": "CA", "ship_phone": "902 555 0100", "ship_note": "Ring twice", "currency": "CAD", "terms": 30, "language": "ZH", "taxes": ["HST_NS"], "note": "Pays by cheque"}


def test_a_customer_keeps_every_field_and_every_version(tw):
    r = put(tw, "CUSTOMER", values=FULL)
    a = r["record"]
    assert (r["outcome"], a["version_no"], a["state"], a["origin"], a["values"]) == ("RECORDED", 1, "ACTIVE", "PERSON", FULL)
    # the same content is no new version; an empty value takes the field away
    assert put(tw, "CUSTOMER", id=a["id"], version_no=1, values=FULL)["outcome"] == "UNCHANGED"
    b = put(tw, "CUSTOMER", id=a["id"], version_no=1, values={"phone_2": "", "terms": "45"}, reason="New terms agreed")["record"]
    assert (b["version_no"], b["values"]) == (2, {**{k: v for k, v in FULL.items() if k != "phone_2"}, "terms": 45})
    # somebody else changed it meanwhile: nothing is overwritten
    r = call(tw, "catalog_set", kind="CUSTOMER", id=a["id"], version_no=1, values={"terms": "60"})
    assert (r["code"], r["version_no"]) == ("E-STATE-TRANSITION", 2)
    p = one(tw, a)
    assert [(v["version_no"], v["values"]["terms"], v.get("reason"), v["origin"]) for v in p["versions"]] == [(2, 45, "New terms agreed", "PERSON"), (1, 30, None, "PERSON")] and p["papers"] == 0
    assert p["versions"][0]["set_by"] and p["may"] is True and p["own_books"] is False
    assert p["choices"]["currencies"][:2] == ["CAD", "USD"] and len(p["choices"]["provinces"]) == 13 and len(p["choices"]["countries"]) == 249 and p["choices"]["accounts"] == []
    # the database keeps what was written: a version can neither be changed nor removed
    for q in ("UPDATE tfai_trade_version SET name = 'Other' WHERE record_id = %s", "DELETE FROM tfai_trade_version WHERE record_id = %s"):
        with pytest.raises(psycopg.Error):
            tw["inst"].sql(q, [a["id"]])


def test_the_list_finds_a_record_by_its_name_and_by_its_contents(tw):
    add(tw, "CUSTOMER", "Quartz Lantern Ltd.", bill_city="Kingston", bill_province="ON", bill_postal="K7L 1A1", bill_line1="3 Bay Street")
    for q in ("quartz", "KINGSTON", "k7l 1a1"):
        assert [r["name"] for r in lst(tw, "CUSTOMER", q=q)["rows"]] == ["Quartz Lantern Ltd."], q
    r = lst(tw, "CUSTOMER", q="no such customer")
    assert (r["count"], r["rows"]) == (0, []) and r["active"] >= 1
    assert call(tw, "catalog_list", kind="CUSTOMER", q="x" * 121)["code"] == "E-INPUT"
    assert call(tw, "catalog_list", kind="LEDGER")["code"] == "E-INPUT"


# 16.14
def test_the_same_name_is_a_question_and_a_customer_with_an_invoice_stays(tw):
    sell(tw, "Acme Industrial", "1130.00", "2026-06-20", "3001", tax="130.00", subtotal="1000.00")
    taken_in(tw, "INCOME")
    a = add(tw, "CUSTOMER", "Acme Industrial")
    r = call(tw, "catalog_set", kind="CUSTOMER", values={"name": "ACME  Industrial."})
    assert (r["code"], r["id"], r["name"], r["state"], r["field"]) == ("E-NAME-EXISTS", a["id"], "Acme Industrial", "ACTIVE", "name")
    b = put(tw, "CUSTOMER", values={"name": "ACME Industrial"}, second=True)["record"]
    assert b["id"] != a["id"] and one(tw, a)["papers"] == 1
    # with an invoice under its name it can only be archived
    r = call(tw, "catalog_set", kind="CUSTOMER", id=a["id"], version_no=1, action="DELETE")
    assert (r["code"], r["name"]) == ("E-TRADE-USED", "Acme Industrial")
    assert put(tw, "CUSTOMER", id=a["id"], version_no=1, action="ARCHIVE")["record"]["state"] == "ARCHIVED"
    assert put(tw, "CUSTOMER", id=a["id"], version_no=2, action="ARCHIVE")["outcome"] == "UNCHANGED"
    assert call(tw, "catalog_set", kind="CUSTOMER", id=a["id"], version_no=2, values={"terms": "10"})["code"] == "E-TRADE-ARCHIVED"
    assert a["id"] in [x["id"] for x in lst(tw, "CUSTOMER", state="ARCHIVED")["rows"]] and a["id"] not in [x["id"] for x in lst(tw, "CUSTOMER")["rows"]]
    assert put(tw, "CUSTOMER", id=a["id"], version_no=2, action="RESTORE")["record"]["state"] == "ACTIVE"
    # the currency of its invoices is the currency of the customer
    assert faults(call(tw, "catalog_set", kind="CUSTOMER", id=a["id"], version_no=3, values={"currency": "USD"})) == {"currency": "The currency cannot change, because invoices exist in CAD. Add a second record."}


def test_a_record_that_nothing_uses_can_be_deleted(tw):
    a = add(tw, "CUSTOMER", "Typed by mistake", note="Synthetic note")
    assert put(tw, "CUSTOMER", id=a["id"], version_no=1, action="DELETE")["outcome"] == "DELETED"
    assert call(tw, "catalog_list", kind="CUSTOMER", id=a["id"])["code"] == "E-NOT-FOUND"
    assert call(tw, "catalog_set", kind="CUSTOMER", id=a["id"], version_no=2, values={"name": "Back again"})["code"] == "E-NOT-FOUND"
    assert tw["inst"].sql("SELECT state, content FROM tfai_trade_version WHERE record_id = %s ORDER BY version_no DESC LIMIT 1", [a["id"]]) == [("DELETED", {"name": "Typed by mistake"})]
    assert add(tw, "CUSTOMER", "Typed by mistake")["no"] > a["no"]  # the name is free again, the number is not given twice
    log = json.dumps(web(tw, "log_list", limit=200))
    assert all(t in log for t in (f"Customer {a['no']} added.", f"Customer {a['no']} deleted.")) and "Typed by mistake" not in log


def test_two_people_who_add_the_same_name_at_once_get_one_record_and_one_question(tw):
    with ThreadPoolExecutor(2) as pool:
        rs = list(pool.map(lambda _: call(tw, "catalog_set", kind="PRODUCT", values={"name": "Site visit", "price": "95.00"}), range(2)))
    assert sorted(r.get("code") or r["outcome"] for r in rs) == ["E-NAME-EXISTS", "RECORDED"], rs


def test_names_on_accepted_invoices_are_offered_once(tw):
    for name, day, no in (("Birch and Co", "2026-05-04", "3101"), ("BIRCH AND CO.", "2026-06-04", "3102"), ("Cedar Advisory", "2026-06-05", "3103")):
        sell(tw, name, "113.00", day, no, tax="13.00", subtotal="100.00")
    taken_in(tw, "INCOME")
    f = {x["name"]: x for x in lst(tw, "CUSTOMER", view="FOUND")["found"]}
    assert {n: (x["papers"], x["currency"], x["last_day"]) for n, x in f.items()} == {"BIRCH AND CO.": (2, "CAD", "2026-06-04"), "Cedar Advisory": (1, "CAD", "2026-06-05")}  # Acme Industrial has a record already
    assert lst(tw, "CUSTOMER")["found"] == 2
    r = web(tw, "catalog_take", kind="CUSTOMER", keys=[f["BIRCH AND CO."]["key"], "NOSUCHKEY"])
    assert (r["outcome"], r["taken"]) == ("RECORDED", 1)
    a = lst(tw, "CUSTOMER", q="birch")["rows"][0]
    assert (a["name"], a["origin"], a["values"]) == ("BIRCH AND CO.", "INVOICES", {"name": "BIRCH AND CO.", "currency": "CAD"}) and one(tw, a)["papers"] == 2
    assert web(tw, "catalog_take", kind="CUSTOMER", keys=[f["BIRCH AND CO."]["key"]])["outcome"] == "UNCHANGED"
    assert [x["name"] for x in lst(tw, "CUSTOMER", view="FOUND")["found"]] == ["Cedar Advisory"]
    assert call(tw, "catalog_take", kind="CUSTOMER", keys=[])["code"] == "E-INPUT"
    assert "Customers: 1 taken from invoices." in json.dumps(web(tw, "log_list", limit=200))


def test_the_t4a_answer_of_a_supplier_is_kept_once_in_the_register(tw):
    def payees():
        return {e["values"]["name"]: e["values"]["t4a"] for e in web(tw, "register_list", fiscal_year=2026)["entries"] if e["kind"] == "PAYEE"}

    buy(tw, "Granite Legal", "565.00", "2026-06-15")
    taken_in(tw, "EXPENSE")
    a = add(tw, "SUPPLIER", "Granite Legal", t4a="YES", gst_number="123456782RT0001")
    assert (a["t4a"], a["values"]) == ("YES", {"name": "Granite Legal", "gst_number": "123456782RT0001", "currency": "CAD"}) and payees()["Granite Legal"] == "YES"
    assert put(tw, "SUPPLIER", id=a["id"], version_no=1, values={"t4a": "YES"})["outcome"] == "UNCHANGED"
    assert faults(call(tw, "catalog_set", kind="SUPPLIER", id=a["id"], version_no=1, values={"t4a": "MAYBE"})) == {"t4a": "Choose yes or no."}
    # the answer goes along with a new name, and the invoices of the old name still belong to the supplier
    b = put(tw, "SUPPLIER", id=a["id"], version_no=1, values={"name": "Granite Legal LLP"})["record"]
    assert (b["t4a"], payees()["Granite Legal LLP"], one(tw, b)["papers"]) == ("YES", "YES", 1)
    c = put(tw, "SUPPLIER", id=a["id"], version_no=2, values={"t4a": "NO"})["record"]
    assert (c["t4a"], c["version_no"], payees()["Granite Legal LLP"]) == ("NO", 2, "NO")  # the record itself did not change


# ---------------------------------------------------------------- 3. sales taxes
def taxes(w, day, kind="PRODUCT"):
    return {t["code"]: t for t in lst(w, kind, view="FORM", day=day)["choices"]["taxes"]}


@contextmanager
def taken_in(w, side):
    """The confirmed readings become rows of the invoices, as every look at the invoice check does."""
    w["inst"].sql("SELECT tfai_invoice_register_all(%s, %s, %s)", [w["bk"].cid, w["bk"].owner["id"], side])


@contextmanager
def registration(w, **values):
    """The accepted settings with another registration for a while; how settings change has its own tests."""
    with psycopg.connect(w["inst"].super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        old = c.execute("SELECT version_no, content FROM tfai_settings_version WHERE company_id = %s AND state = 'ACCEPTED'", [w["bk"].cid]).fetchone()
        change = "UPDATE tfai_settings_version SET content = x.c, content_sha256 = encode(sha256(convert_to(x.c::text, 'UTF8')), 'hex') FROM (SELECT %s::jsonb) x (c) WHERE company_id = %s AND version_no = %s"
        c.execute(change, [json.dumps({**old[1], "tax": {**old[1]["tax"], **values}}), w["bk"].cid, old[0]])
        try:
            yield
        finally:
            c.execute(change, [json.dumps(old[1]), w["bk"].cid, old[0]])


def test_the_rates_of_the_cra_stand_ready_by_day_and_province(tw):
    ready = lst(tw, "TAX", day="2026-07-10")
    assert {t["code"]: (D(str(t["rate"])), t["places"]) for t in ready["ready"] if t["rate"]} == {
        "GST": (D(5), ["AB", "BC", "MB", "NT", "NU", "QC", "SK", "YT"]), "HST_ON": (D(13), ["ON"]), "HST_NB": (D(15), ["NB"]), "HST_NL": (D(15), ["NL"]), "HST_NS": (D(14), ["NS"]), "HST_PE": (D(15), ["PE"])}
    assert {t["code"] for t in ready["ready"] if not t["rate"]} == {"GST_ZERO", "GST_EXEMPT"}
    assert ready["source"]["url"].startswith("https://www.canada.ca/") and ready["source"]["read_on"] and ready["registration"]["registered"] is True
    assert [D(str(taxes(tw, day)["HST_NS"]["rate"])) for day in ("2025-03-31", "2025-04-01")] == [D(15), D(14)]


# 16.17, the day of the registration; the invoice itself comes with the invoices
def test_gst_and_hst_are_offered_from_the_day_of_the_registration(tw):
    with registration(tw, **{"F-036": True, "F-038": "2026-03-01"}):
        assert [(taxes(tw, d)["HST_ON"]["allowed"], taxes(tw, d)["HST_ON"].get("why")) for d in ("2026-02-28", "2026-03-01")] == [(False, "2026-03-01"), (True, None)]
        assert taxes(tw, "2026-02-28")["GST_EXEMPT"]["allowed"] is True
    with registration(tw, **{"F-036": False}):
        assert (taxes(tw, "2026-07-10")["GST"]["allowed"], taxes(tw, "2026-07-10")["GST"]["why"]) == (False, "NOT_REGISTERED")
    assert taxes(tw, "2026-07-10")["HST_ON"]["allowed"] is True
    n = another(tw, "TRU", "CO-TRU Synthetic")  # nobody has said yet whether it is registered
    assert (taxes(n, "2026-07-10")["HST_ON"]["allowed"], taxes(n, "2026-07-10")["HST_ON"]["why"]) == (False, "UNKNOWN")


# 16.16, the rates by day; what they come to on an invoice comes with the invoices
def test_an_own_tax_has_its_rate_from_a_day_on(tw):
    a = add(tw, "TAX", "Eco contribution", short="ECO", rates=[{"from": "2026-07-01", "rate": "9"}, {"from": "2026-01-01", "rate": "8.00 %"}], number="R-7", recoverable="no")
    assert a["values"]["rates"] == [{"from": "2026-01-01", "rate": "8"}, {"from": "2026-07-01", "rate": "9"}]
    b = add(tw, "TAX", "Levy on top", short="LEVY", rates=[{"from": "2026-01-01", "rate": "2.5"}], on_top="YES")
    got = {day: taxes(tw, day)[a["code"]] for day in ("2025-12-31", "2026-01-01", "2026-06-30", "2026-07-01")}
    assert [(t["allowed"], t.get("rate") and D(str(t["rate"])), t.get("why")) for t in got.values()] == [(False, None, "NO_RATE"), (True, D(8), None), (True, D(8), None), (True, D(9), None)]
    assert (got["2026-07-01"]["origin"], got["2026-07-01"]["short"], got["2026-07-01"]["on_top"]) == ("OWN", "ECO", False) and taxes(tw, "2026-07-01")[b["code"]]["on_top"] is True
    # a tax in use can be archived, not deleted; an archived one is not offered any more
    c = add(tw, "CUSTOMER", "Dune Outfitters", taxes=["HST_ON", a["code"]])
    assert call(tw, "catalog_set", kind="TAX", id=a["id"], version_no=1, action="DELETE")["code"] == "E-TRADE-USED"
    put(tw, "TAX", id=a["id"], version_no=1, action="ARCHIVE")
    assert a["code"] not in taxes(tw, "2026-07-10")
    assert faults(call(tw, "catalog_set", kind="CUSTOMER", id=c["id"], version_no=1, values={"taxes": [a["code"]]})) == {"taxes": f"There is no such tax: {a['code']}"}
    d = add(tw, "TAX", "Eco contribution of the city", short="eco", rates=[{"from": "2026-01-01", "rate": "1"}])
    assert faults(call(tw, "catalog_set", kind="TAX", id=a["id"], version_no=2, action="RESTORE")) == {"short": "There is a tax with this short name already."}
    assert put(tw, "TAX", id=d["id"], version_no=1, action="DELETE")["outcome"] == "DELETED" and put(tw, "TAX", id=a["id"], version_no=2, action="RESTORE")["record"]["state"] == "ACTIVE"


def test_the_fields_of_an_own_tax(tw):
    ok = {"name": "City levy", "short": "CITY", "rates": [{"from": "2026-01-01", "rate": "1"}]}
    for change, want in (({"short": ""}, {"short": "Enter the short name that stands on the invoice."}), ({"short": "G.S.T."}, {"short": "GST and HST are in the list already, with the rates of the CRA."}),
                         ({"short": "x" * 13}, {"short": "At most 12 characters; 13 were typed."}), ({"rates": []}, {"rates_1_rate": "Enter at least one rate with its first day."}),
                         ({"rates": [{"from": "2026-02-30", "rate": "1"}]}, {"rates_1_from": "Enter the first day of this rate."}), ({"rates": [{"from": "2026-01-01", "rate": "101"}]}, {"rates_1_rate": "Enter a rate from 0 to 100 percent with at most 4 decimals."}),
                         ({"rates": [{"from": "2026-01-01", "rate": "1"}, {"from": "2026-01-01", "rate": "2"}]}, {"rates_2_from": "A rate from this day exists already."}), ({"on_top": "perhaps"}, {"on_top": "Choose yes or no."})):
        assert check(tw, "TAX", **{**ok, **change})[1] == want, change
    assert check(tw, "TAX", **ok) == ({**ok}, {})


# ---------------------------------------------------------------- 4. the look and texts, the logo
def picture(width, height, size=0, kind="png"):
    if kind == "jpg":
        b = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xc0\x00\x11\x08" + struct.pack(">HH", height, width) + b"\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01\xff\xd9"
    else:
        def part(name, data):
            return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
        b = b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(b"\x00" + bytes(width) for _ in range(height)))) + part(b"IEND", b"")
    return base64.b64encode(b + bytes(max(size - len(b), 0))).decode()


def test_the_look_is_one_record_and_an_own_text_replaces_the_text_of_the_program(tw):
    first = lst(tw, "LOOK")
    assert first.get("record") is None and len(first["mail"]) == 15 and first["mail"]["INVOICE_EN"]["subject"] == "Invoice {number} from {company}"
    a = put(tw, "LOOK", values={"layout": "TWO_LANGUAGES", "colour": "1F4E79", "remind": [-3, 7], "mail": {"INVOICE_EN": {"subject": "Your invoice {number}", "body": "Hello {customer}"}, "REMINDER_ZH": {"subject": "发票 {number}"}}})["record"]
    assert (a["version_no"], a["values"]["mail"]["INVOICE_EN"], a["values"]["remind"]) == (1, {"subject": "Your invoice {number}", "body": "Hello {customer}"}, [-3, 7])
    # one text back to the text of the program; the others stay
    b = put(tw, "LOOK", version_no=1, values={"mail": {"INVOICE_EN": None}})["record"]
    assert b["values"]["mail"] == {"REMINDER_ZH": {"subject": "发票 {number}"}} and b["values"]["layout"] == "TWO_LANGUAGES"
    assert faults(call(tw, "catalog_set", kind="LOOK", version_no=2, values={"mail": {"QUOTE_EN": {"body": "Dear {custmer}"}}})) == {"QUOTE_EN_body": "This word is not known: {custmer}"}
    assert call(tw, "catalog_set", kind="LOOK", version_no=1, values={"layout": "CLEAR"})["code"] == "E-STATE-TRANSITION"
    assert call(tw, "catalog_set", kind="LOOK", version_no=2, action="DELETE")["code"] == "E-INPUT"
    assert tw["inst"].sql("SELECT count(*) FROM tfai_trade_record WHERE company_id = %s AND kind = 'LOOK'", [tw["bk"].cid]) == [(1,)]


def test_the_logo_is_a_png_or_jpg_of_a_fitting_size(tw):
    small = "The picture could not be made smaller here. Choose a picture of at most 0.5 MB."
    for data, says in ((base64.b64encode(b"GIF89a" + bytes(60)).decode(), "Choose a picture as PNG or JPG."), (picture(40, 40), "The picture has 40 by 40 pixels. Each side has 50 to 4,000."), (picture(300, 4001), "The picture has 300 by 4001 pixels. Each side has 50 to 4,000."),
                       (picture(300, 100, 524289), small), ("not base64", small)):
        assert faults(call(tw, "catalog_logo_set", data=data)) == {"logo": says}
    assert call(tw, "catalog_logo")["code"] == "E-NOT-FOUND" and web(tw, "catalog_logo_set", remove=True)["outcome"] == "UNCHANGED"
    a, b = picture(300, 100), picture(640, 200, kind="jpg")
    assert web(tw, "catalog_logo_set", data=a)["outcome"] == "RECORDED" and web(tw, "catalog_logo_set", data=a)["outcome"] == "UNCHANGED"
    r = web(tw, "catalog_logo")
    assert (r["type"], r["width"], r["height"], r["data"]) == ("image/png", 300, 100, a)
    assert web(tw, "catalog_logo_set", data=b)["outcome"] == "RECORDED"
    r = web(tw, "catalog_logo")
    assert (r["type"], r["width"], r["height"], r["data"]) == ("image/jpeg", 640, 200, b) and lst(tw, "LOOK")["logo"] == {"width": 640, "height": 200, "version_no": 2}
    assert tw["inst"].sql("SELECT version_no, bytes IS NULL FROM tfai_trade_logo WHERE company_id = %s ORDER BY version_no", [tw["bk"].cid]) == [(1, True), (2, False)]  # only the present one keeps its bytes
    assert web(tw, "catalog_logo_set", remove=True)["outcome"] == "RECORDED" and lst(tw, "LOOK").get("logo") is None and call(tw, "catalog_logo")["code"] == "E-NOT-FOUND"
    assert call(tw, "catalog_logo_set", data=a, remove=True)["code"] == "E-INPUT" and call(tw, "catalog_logo_set")["code"] == "E-INPUT"


# ---------------------------------------------------------------- 5. a list as CSV
HEAD = "Customer Name,Email,Contact First Name,Contact Last Name,Customer Currency,Address Line 1,City,Province/State,Postal Code/Zip Code,Payment Terms,Colour"


def file(w, kind, text, name="synthetic.csv"):
    return web(w, "catalog_csv_add", kind=kind, name=name, text=text)["file"]


# 16.15
def test_fifty_customers_from_a_file_three_with_faults(tw):
    n = another(tw, "TRF", "CO-TRF Synthetic")
    lines = [f"Customer {i:02d},c{i}@company.ca,Pat,Example {i},CAD,{i} Front Street,Toronto,Ontario,M5V 1A1,Net 30,blue" for i in range(1, 51)]
    lines[9] = '"=HYPERLINK(""x"")",c10@company.ca,,,usd,,,,,Due on receipt,'          # line 11: a name that begins like a formula
    lines[19] = "Customer 20,c20@,,,CAD,,,,,,=1+1"                                    # line 21: the e-mail address
    lines[29] = ",c30@company.ca,,,CAD,,,,,,"                                          # line 31: no name
    lines[39] = "Customer 05,c40@company.ca,,,CAD,9 Front Street,Toronto,ON,M5V,,"     # line 41: the postal code, and a name of line 6
    f = file(n, "CUSTOMER", "\ufeff" + HEAD + "\r\n" + "\r\n".join(lines) + "\r\n")
    assert (f["lines"], f["good"]) == (50, 47) and len(f["sample"]) == 10
    assert {d["line"]: {x["field"]: x["says"] for x in d["faults"]} for d in f["doubtful"]} == {
        21: {"email": "This is not an e-mail address. It has the form name@domain."}, 31: {"name": "Enter a name."},
        41: {"bill_postal": "The postal code has the form A1A 1A1.", "name": "The name stands in line 6 of the file already."}}
    assert f["map"] == {"name": [1], "email": [2], "contact": [3, 4], "currency": [5], "bill_line1": [6], "bill_city": [7], "bill_province": [8], "bill_postal": [9], "terms": [10]}  # nothing fits the column Colour
    assert lst(n, "CUSTOMER")["active"] == 0  # nothing is recorded before a person takes the lines
    f = web(n, "catalog_csv_take", file_id=f["id"])["file"]
    assert (f["taken"], [x["line"] for x in f["left"]]) == (47, [21, 31, 41])
    r = lst(n, "CUSTOMER")
    assert (r["active"], len(r["rows"])) == (47, 47)
    a = lst(n, "CUSTOMER", q="customer 01")["rows"][0]
    assert (a["origin"], a["values"]) == ("FILE", {"name": "Customer 01", "email": "c1@company.ca", "contact": "Pat Example 1", "currency": "CAD", "bill_line1": "1 Front Street", "bill_city": "Toronto", "bill_province": "ON",
                                                   "bill_postal": "M5V 1A1", "bill_country": "CA", "terms": 30})
    a = lst(n, "CUSTOMER", q="hyperlink")["rows"][0]
    assert a["values"] == {"name": '=HYPERLINK("x")', "email": "c10@company.ca", "currency": "USD", "terms": 0}
    # what was left comes back as a file, with the reasons and without a formula
    left = lst(n, "CUSTOMER", view="LEFT", id=f["id"])
    rows = list(csv.reader(io.StringIO(left["csv"])))
    assert rows[0] == ["Line", "Reason", *HEAD.split(",")] and [x[0] for x in rows[1:]] == ["21", "31", "41"]
    assert rows[1][1] == "email: This is not an e-mail address. It has the form name@domain." and rows[1][-1] == "'=1+1" and rows[2][1] == "name: Enter a name."
    # corrected, the same file can come again: the mark before the formula goes away, and nothing is taken twice
    assert web(n, "catalog_csv_take", file_id=f["id"])["outcome"] == "UNCHANGED"
    again = file(n, "CUSTOMER", left["csv"].replace("c20@", "c20@company.ca").replace('"M5V"', '"M5V 1A1"').replace("Customer 05", "Customer 51"))
    assert (again["lines"], again["good"], [d["line"] for d in again["doubtful"]]) == (3, 2, [3])
    assert web(n, "catalog_csv_take", file_id=again["id"])["file"]["taken"] == 2 and lst(n, "CUSTOMER")["active"] == 49
    log = json.dumps(web(n, "log_list", limit=200))
    assert "Customers: 47 taken from a CSV file, 3 left." in log and n["inst"].sql("SELECT count(*) FROM tfai_trade_file WHERE body IS NOT NULL AND company_id = %s", [n["bk"].cid]) == [(0,)]


def test_other_forms_of_a_file(tw):
    n = another(tw, "TRG", "CO-TRG Synthetic")
    # semicolons, a quoted cell over two lines, a price as people write it
    f = file(n, "PRODUCT", 'Item;Details;Unit price;Tax\nDesign;"Two\nlines";1,250.50;HST Ontario\nTravel;;$80;GST\nNothing;;free;\n')
    assert (f["good"], [(d["line"], [x["field"] for x in d["faults"]]) for d in f["doubtful"]]) == (2, [(4, ["price"])])
    assert f["sample"][0]["values"] == {"name": "Design", "description": "Two\nlines", "price": "1250.50", "taxes": ["HST_ON"], "currency": "CAD"} and f["sample"][1]["values"]["taxes"] == ["GST"]
    # a person says which column is which
    f = file(n, "SUPPLIER", "Who,What\nGranite Legal,g@company.ca\n")
    assert f["nameless"] is True and call(n, "catalog_csv_take", file_id=f["id"])["code"] == "E-CSV-NAME"
    g = lst(n, "SUPPLIER", view="FILE", id=f["id"], map={"name": [1], "email": [2]})["file"]
    assert g["good"] == 1 and web(n, "catalog_csv_take", file_id=f["id"], map={"name": [1], "email": [2]})["file"]["taken"] == 1
    assert lst(n, "SUPPLIER")["rows"][0]["values"] == {"name": "Granite Legal", "email": "g@company.ca", "currency": "CAD"}
    f = file(n, "SUPPLIER", "Vendor\nGranite Legal\nMaple Computers\n")
    assert [(d["line"], d["faults"][0]["says"]) for d in f["doubtful"]] == [(2, "A record with this name exists already.")]
    for wrong in ({"name": [2]}, {"name": []}, {"name": 1}, {"contacts": [1]}, []):
        assert call(n, "catalog_csv_take", file_id=f["id"], map=wrong)["code"] == "E-INPUT", wrong
    # another file of the same kind takes its place
    file(n, "SUPPLIER", "Vendor\nOther\n")
    assert call(n, "catalog_csv_take", file_id=f["id"])["code"] == "E-CSV-REPLACED"
    for text, code, more in (("", "E-CSV-EMPTY", {}), ("Vendor\n\n", "E-CSV-EMPTY", {}), ('Vendor\n"open\n', "E-CSV-QUOTE", {"line": 2}), (f"Vendor,Note\nA,B\nC,{SIN}\n", "E-CSV-PRIVATE", {"line": 3}), ("Vendor\n" + "a\n" * 1001, "E-CSV-LINES", {"lines": 1001}),
                             ("Vendor\n" + "a" * 2097152, "E-CSV-SIZE", {})):
        r = call(n, "catalog_csv_add", kind="SUPPLIER", name="synthetic.csv", text=text)
        assert (r["code"], {k: r[k] for k in more}) == (code, more)
    assert call(n, "catalog_csv_add", kind="TAX", name="synthetic.csv", text="Name\nA\n")["code"] == "E-INPUT"


def test_a_thousand_lines_are_read_and_taken_in_time(tw):
    n = another(tw, "TRM", "CO-TRM Synthetic")
    text = HEAD + "\n" + "".join(f"Customer {i:04d},c{i}@company.ca,Pat,Example,CAD,{i} Front Street,Toronto,ON,M5V 1A1,Net 30,\n" for i in range(1000))
    a = time.monotonic()
    f = file(n, "CUSTOMER", text)
    b = time.monotonic()
    assert f["good"] == 1000 and web(n, "catalog_csv_take", file_id=f["id"])["file"]["taken"] == 1000
    c = time.monotonic()
    assert b - a < 10 and c - b < 20, (b - a, c - b)
    r = lst(n, "CUSTOMER", offset=950)
    assert (r["count"], [len(r["rows"]), r["rows"][0]["name"], r["rows"][-1]["name"]]) == (1000, [50, "Customer 0950", "Customer 0999"]) and time.monotonic() - c < 5


# ---------------------------------------------------------------- 6. a company that keeps its books here
def test_accounts_are_chosen_when_the_books_are_kept_here(tw):
    n = another(tw, "TRO", "CO-TRO Synthetic")
    n["inst"].sql("SELECT tfai_chart_open(%s, %s)", [n["bk"].cid, n["bk"].owner["id"]])
    f = lst(n, "PRODUCT", view="FORM")
    by_grp = {g: [a["id"] for a in f["choices"]["accounts"] if a["grp"] == g] for g in ("INCOME", "EXPENSE", "ASSET")}
    assert f["own_books"] is True and all(by_grp.values())
    assert faults(call(n, "catalog_set", kind="PRODUCT", values={"name": "Design", "price": "80.00"})) == {"income_account": "Choose where a sale of this product counts."}
    assert faults(call(n, "catalog_set", kind="PRODUCT", values={"name": "Design", "price": "80.00", "income_account": by_grp["EXPENSE"][0]})) == {"income_account": "Choose an income account of the list."}
    bank = str(n["inst"].sql("SELECT id FROM tfai_chart_account WHERE company_id = %s AND special = 'RECEIVABLE' LIMIT 1", [n["bk"].cid])[0][0])
    assert faults(call(n, "catalog_set", kind="SUPPLIER", values={"name": "Granite Legal", "account": bank})) == {"account": "Choose a cost or asset account of the list."}
    a = add(n, "PRODUCT", "Design", price="80.00", income_account=by_grp["INCOME"][0])
    assert a["values"]["income_account"] == by_grp["INCOME"][0]
    assert add(n, "PRODUCT", "Printer paper", price="12.00", cost_account=by_grp["EXPENSE"][0])["values"]["cost_account"] == by_grp["EXPENSE"][0]
    assert add(n, "SUPPLIER", "Granite Legal", account=by_grp["EXPENSE"][0])["version_no"] == 1


# ---------------------------------------------------------------- 7. who may do what
def test_a_user_of_a_cpa_keeps_customers_and_products_but_not_suppliers_and_taxes(pw):
    def no(r):
        assert r.get("ok") is False, r
        return r["code"]

    a = by(pw, "uma", "catalog_set", "K1", kind="CUSTOMER", values={"name": "Maple Stone Ltd."})
    assert (a["ok"], a["record"]["origin"]) == (True, "PERSON"), a
    a = a["record"]
    assert by(pw, "uma", "catalog_set", "K1", kind="PRODUCT", values={"name": "Design", "price": "80.00"})["ok"] and by(pw, "uma", "catalog_set", "K1", kind="LOOK", values={"layout": "CLEAR"})["ok"]
    assert by(pw, "uma", "catalog_logo_set", "K1", data=picture(300, 100))["ok"] and by(pw, "uma", "catalog_logo", "K1")["ok"]
    assert by(pw, "uma", "catalog_csv_add", "K1", kind="PRODUCT", name="synthetic.csv", text="Item,Price\nTravel,1.00\n")["file"]["good"] == 1
    for kind, values in (("SUPPLIER", {"name": "Granite Legal"}), ("TAX", {"name": "City levy", "short": "CITY", "rates": [{"from": "2026-01-01", "rate": "1"}]})):
        assert no(by(pw, "uma", "catalog_set", "K1", kind=kind, values=values)) == "E-AUTH-ROLE"
        assert by(pw, "uma", "catalog_list", "K1", kind=kind)["may"] is False
        assert by(pw, "ada", "catalog_set", "K1", kind=kind, values=values)["ok"], kind
    assert no(by(pw, "uma", "catalog_csv_add", "K1", kind="SUPPLIER", name="synthetic.csv", text="Vendor\nA\n")) == "E-AUTH-ROLE"
    assert no(by(pw, "uma", "catalog_take", "K1", kind="SUPPLIER", keys=["A"])) == "E-AUTH-ROLE"
    # every other company is closed: to another user, to the CPA of other companies, to the administrator
    for who, co in (("uri", "K1"), ("ada", "O1"), ("admin", "K1")):
        for tool, p in (("catalog_list", {"kind": "CUSTOMER"}), ("catalog_set", {"kind": "CUSTOMER", "values": {"name": "X"}}), ("catalog_logo", {})):
            assert no(by(pw, who, tool, co, **p)) == "E-NOT-FOUND", (who, tool)
    # the record of one company cannot be opened through another company of the same CPA
    assert no(by(pw, "ada", "catalog_list", "K2", kind="CUSTOMER", id=a["id"])) == "E-NOT-FOUND"
    assert no(by(pw, "ada", "catalog_set", "K2", kind="CUSTOMER", id=a["id"], version_no=1, values={"terms": "5"})) == "E-NOT-FOUND"
    assert by(pw, "ada", "catalog_list", "K2", kind="CUSTOMER")["active"] == 0


def test_an_ai_may_prepare_records_and_leaves_the_rest_to_a_person(pw):
    r = ai(pw, "admin", "catalog_set", "O1", kind="CUSTOMER", values={"name": "Quartz Lantern Ltd.", "terms": "Net 30"})
    assert faults(r) == {"terms": "Enter 0 to 365 days."}  # the same check, with the same words
    r = ai(pw, "admin", "catalog_set", "O1", kind="CUSTOMER", values={"name": "Quartz Lantern Ltd.", "terms": 30})
    assert (r["ok"], r["record"]["origin"]) == (True, "AI"), r
    a = r["record"]
    assert ai(pw, "admin", "catalog_list", "O1", kind="CUSTOMER", q="quartz")["count"] == 1
    for tool, p in (("catalog_set", {"kind": "TAX", "values": {"name": "City levy", "short": "CITY", "rates": [{"from": "2026-01-01", "rate": "1"}]}}), ("catalog_set", {"kind": "LOOK", "values": {"layout": "CLEAR"}}),
                    ("catalog_set", {"kind": "CUSTOMER", "id": a["id"], "version_no": 1, "action": "ARCHIVE"}), ("catalog_set", {"kind": "CUSTOMER", "id": a["id"], "version_no": 1, "action": "DELETE"}), ("catalog_take", {"kind": "CUSTOMER", "keys": ["A"]}),
                    ("catalog_csv_add", {"kind": "CUSTOMER", "name": "synthetic.csv", "text": "Name\nA\n"}), ("catalog_csv_take", {"file_id": a["id"]}), ("catalog_logo_set", {"remove": True}), ("catalog_list", {"kind": "CUSTOMER", "view": "FILE", "id": a["id"]})):
        r = ai(pw, "admin", tool, "O1", **p)
        assert (r["ok"], r["code"]) == (False, "E-USER-ACTION-REQUIRED"), (tool, r)
    assert f"Customer {a['no']} added by the AI assistant." in json.dumps(by(pw, "admin", "log_list", "O1", limit=200))
