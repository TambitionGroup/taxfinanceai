# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7 (R-277; criterion 22.15): every field rule of the step, F-468 to F-527 of docs/design/TFAI_R1B_Field_Rule_Table.csv, with a right and a wrong value, by page and by call.
The real Worker opens the page, changes the field as a person does and presses the button (worker/test/field_rules.mjs); the program behind it is the real one. A wrong value comes back with
the sentence of its rule beside the field, in each of the three languages; the same values are refused when an AI sends them; nothing is stored. The right value is taken.
One fixture does everything once and keeps what came back; the tests below look at it rule by rule, so one run names every rule that does not hold. Every name, number and amount is made up."""
import base64
import csv
import hashlib
import json
import os
import re
import secrets
import subprocess
import uuid
from html.parser import HTMLParser
from pathlib import Path

import psycopg
import pytest

from . import coa_seed
from .platform_world import platform  # noqa: F401
from .test_bank_files import arrives, ofx
from .test_bill_papers import acc, read
from .test_bill_papers import firm as shop
from .test_book_accounts import did as laid
from .test_book_accounts import lay
from .test_change_over import firm as earlier
from .test_change_over import ready as prepared
from .test_dividends import into
from .test_invoice_review import ai
from .test_ledger_book import bank
from .test_sale_papers import (
    HOME,
    NOW,
    customer,
    income,
    invoice,
    leave,
    look,
    row,
    sale,
)
from .test_settle_papers import company, money
from .test_trade_records import add, picture
from .test_transactions import STAFF_OWNER, enter, out, part
from .test_worker import WORKER, _uri
from .test_wp02_intake import at
from .test_wp13_invoices import buy, web
from .test_wp15_registers import made, paper, put

ROOT = Path(__file__).resolve().parent.parent
RULES = [f"F-{n}" for n in range(468, 528)]
LANGS = ("en", "zh", "zht")
WHY = "Enter the reason, at least 3 characters."
LONG = "abcdefghij" * 6 + "k"  # 61 characters
ACCOUNT = "Choose an account. The row stays unticked until then."
# a call is written down, also a refused one, and the page says when it was last used; everything else has to stay as it was
TRACES = {"tfai_audit_event", "tfai_call_entry", "tfai_call_verified", "tfai_web_session"}


# ---------------------------------------------------------------- reading a page
class Node:
    def __init__(self, tag, attrs, up):
        self.tag, self.attrs, self.up, self.inside = tag, attrs, up, []

    def all(self):
        for x in self.inside:
            if isinstance(x, Node):
                yield x
                yield from x.all()

    def text(self):
        return re.sub(r"\s+", " ", " ".join(x.text() if isinstance(x, Node) else x for x in self.inside)).strip()

    def has(self, cls):
        return cls in (self.attrs.get("class") or "").split()


ALONE = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}


class Page(HTMLParser):
    def __init__(self, html):
        super().__init__(convert_charrefs=True)
        self.root = self.now = Node("", {}, None)
        self.feed(html)
        self.close()

    def handle_starttag(self, tag, attrs):
        n = Node(tag, dict(attrs), self.now)
        self.now.inside.append(n)
        if tag not in ALONE:
            self.now = n

    def handle_startendtag(self, tag, attrs):
        self.now.inside.append(Node(tag, dict(attrs), self.now))

    def handle_endtag(self, tag):
        x = self.now
        while x.up and x.tag != tag:
            x = x.up
        if x.up:
            self.now = x.up

    def handle_data(self, data):
        self.now.inside.append(data)


def flat(text):
    return re.sub(r"\s+", "", text or "")


def holds(node, says):
    return flat(says) in flat(node.text())


def boxed(n):
    """What a field stands in: the field, a row of a table or list, a group of questions, a part of the form."""
    return n.tag in ("li", "tr", "td", "fieldset") or n.has("field") or n.has("part")


def beside(html, c, says):
    """None when the sentence stands at its place on this page, otherwise what was found."""
    root, place = Page(html).root, c["at"]
    every = list(root.all())
    if place == "needs":
        return None if any("data-needs" in n.attrs and holds(n, says) for n in every) else f"not in the list of what is needed: {[n.text()[:300] for n in every if 'data-needs' in n.attrs]}"
    if place == "list":
        return None if any(n.tag == "li" and holds(n, says) for n in every) else f"not in a list: {[n.text()[:200] for n in every if n.has('findings')]}"
    if place == "top":
        return None if any(n.tag in ("p", "div") and (n.has("notice") or n.has("msg") or n.has("done") or n.attrs.get("role")) and holds(n, says) for n in every) else f"no line of the page says it; it stands in {[(n.tag, n.attrs) for n in every if holds(n, says)][-2:]}"
    forms = [f for f in every if f.tag == "form" and (f.attrs.get("action") == c["action"] or any(b.attrs.get("formaction") == c["action"] for b in f.all()) if c["action"] else f.attrs.get("method") == "get")]
    if place and place != "row":  # a sum or a mark that belongs to no single field
        found = [n for f in forms for n in f.all() if n.attrs.get("id") == place]
        return None if any(holds(n, says) for n in found) else f"{place} says {[n.text() for n in found]}"
    near = []
    for f in forms:
        for x in f.all():
            if x.attrs.get("name") != c["field"] or x.attrs.get("type") == "hidden":
                continue
            told = [n for n in every if n.attrs.get("id") in (x.attrs.get("aria-describedby") or "").split()]
            n = x.up
            while n is not None and n is not f:
                if boxed(n):
                    told += [m for m in n.all() if m.has("msg")]
                n = n.up
            if any(holds(n, says) for n in told):
                return None
            near.append([n.text() for n in told])
    return f"beside {c['field']}: {near}" if near else f"no field {c['field']} in {len(forms)} form(s) with {c['action']}"


# ---------------------------------------------------------------- reading an answer
def parts_of(x):
    if isinstance(x, dict):
        yield x
        for v in x.values():
            yield from parts_of(v)
    elif isinstance(x, list):
        for v in x:
            yield from parts_of(v)


def refuses(answer, c):
    """The answer of a tool names this rule with its sentence, or the code of the case."""
    if c.get("code"):
        return any(x.get("code") == c["code"] for x in parts_of(answer))
    return any(x.get("says") == c["says"] and x.get("rule", c["rule"]) == c["rule"] for x in parts_of(answer))


def short(x):
    return json.dumps(x, ensure_ascii=False)[:1500]


# ---------------------------------------------------------------- what is stored
def prints(inst):
    """One print of each table of the program."""
    names = [n for n, in inst.sql("SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname LIKE 'tfai_%' ORDER BY 1") if n not in TRACES]
    return dict(inst.sql(" UNION ALL ".join(f"SELECT '{n}', (SELECT md5(coalesce(string_agg(t::text, '|' ORDER BY t::text), '')) FROM public.{n} t)" for n in names)))


def changed(a, b):
    return sorted(n for n in a if a[n] != b[n])


# ---------------------------------------------------------------- the companies
def signed_in(w):
    """A session of the owner as the Worker holds it; the calls of the tests use the same one."""
    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    inst, user = w["inst"], w["bk"].owner
    have, token = inst.web_session(user), secrets.token_urlsafe(32)
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", [have["binding"], sha(inst.web_subject(user)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    have["token"] = sha(token)
    return token


def books(w0):
    """A: a company whose books of 2026 are kept here, with every kind of record the rules speak of."""
    a = company(w0, "FLA", usd=True)
    a["income"], a["office"], a["travel"] = income(a), acc(a, "Office"), acc(a, "Travel")
    a["chequing"] = money(a)
    for key, name in (("maple", "Maple Works Ltd."), ("oak", "Oak Works Ltd."), ("cedar", "Cedar Works Ltd."), ("willow", "Willow Works Ltd."), ("alder", "Alder Works Ltd.")):
        a[key] = customer(a, name)
    a["dollar"] = customer(a, "Dollar Works Inc.", bill_country="US", bill_city="Buffalo", bill_province="NY", bill_postal="14201", currency="USD", taxes=["GST_ZERO"])
    a["inv1"] = leave(a, invoice(a, a["maple"], row("Design of a sign", "500.00"), date="2026-07-01"))
    a["inv2"] = leave(a, invoice(a, a["maple"], row("Design of a card", "500.00"), date="2026-07-02"))
    a["inv3"] = leave(a, invoice(a, a["oak"], row("Design of a door", "500.00"), date="2026-05-01"))
    a["birch"] = add(a, "SUPPLIER", "Birch Paper", **{k: v for k, v in HOME.items() if k not in ("language", "taxes")})
    a["eco"] = add(a, "TAX", "Eco contribution", short="ECO", rates=[{"from": "2026-01-01", "rate": "8"}])
    line = row("Design of a sign", "400.00", account=a["income"])
    a["draft"] = invoice(a, a["cedar"], line, date="2026-07-10")
    a["quote"] = sale(a, "QUOTE", customer=a["cedar"]["id"], lines=[line], date="2026-07-10")
    a["plan"] = sale(a, "PLAN", customer=a["cedar"]["id"], lines=[line], first="2026-08-01")
    a["ahead"], a["today"] = (invoice(a, a["dollar"], row("Design of a flag", "100.00", account=a["income"]), date=d) for d in ("2026-07-11", "2026-07-10"))
    a["repair"] = add(a, "PRODUCT", "Repair hour", price="80.00", income_account=a["income"])
    a["files"] = [str(paper(a, f"enclosure {n}.pdf")) for n in range(1, 12)]
    a["bus"] = enter(a, "OUT", out(a, "2026-07-03", "12.00", part(a, "Travel"), what="Bus"))
    look(a, layout="CLEAR")
    return a


def buyers(w0):
    """M: papers that wait for an answer: one without an account, one that two bank lines fit, two that name another buyer."""
    m = shop(w0, "FLM")
    src, rid = buy(m, "Larch Supplies", "113.00", "2026-06-15", kind="BILL", confirm=False, number="L-1", buyer=m["name"], gst=None)
    ai(m, rid)
    m["larch"] = f"SRC:{src}"
    m["rowan"] = f"SRC:{read(m, 'Rowan Tools', '226.00', '2026-06-20', 'R-7')[0]}"
    bank(m, "2026-06-01", "2026-06-30", [("2026-06-21", "CHEQUE 101", "-226.00"), ("2026-06-23", "CHEQUE 102", "-226.00")], "1000.00")
    m["others"] = [read(m, name, "56.50", "2026-06-10", number, buyer="Someone Else Ltd") for name, number in (("Aspen Print", "A-1"), ("Elder Print", "E-1"))]
    return m


def holders(w0):
    """D: a company with two shareholders and a profit, and two plans that are accepted already."""
    d = shop(w0, "FLD")
    into(d, "2026-01-05", "100.00", "Common shares")
    into(d, "2026-02-05", "5000.00", "Other income", tax="0")
    second = laid(lay(d, "Company owes Sam Cedar", above=STAFF_OWNER))["name"]
    for who, shares, account in (("Robin Birch", "60 Common", STAFF_OWNER), ("Sam Cedar", "40 Common", second)):
        put(d, "SHAREHOLDER", name=who, relation="SHAREHOLDER", account=account, shares=shares)
    d["plans"] = []
    for _ in range(2):
        r = web(d, "dividend_do", action="ACCEPT", new_id=str(uuid.uuid4()), values={"amount": "500.00", "pay_day": "2026-07-24", "sure": "YES"})
        assert r.get("outcome") == "RECORDED", r
        d["plans"].append(r["record"]["id"])
    d["resolution"] = str(paper(d, "resolution.pdf"))
    d["possible"] = f"{web(d, 'dividend_get')['limits']['possible'] / 100:,.2f}"
    return d


@pytest.fixture(scope="module")
def world(tmp_path_factory, bootstrapped):
    w0 = made(tmp_path_factory, "fld", ledger=False, accept=False)
    inst = w0["inst"]
    inst.as_delivered()
    at(inst, NOW)
    inst.bank_rates(("USD", "2025-12-01", "1.4"), ("USD", "2026-06-10", "1.38"), ("USD", "2026-07-10", "1.37"))
    w = {"inst": inst, "A": books(w0), "M": buyers(w0), "D": holders(w0)}
    w["F"] = company(w0, "FLF")
    arrives(w["F"], ofx([("2026-06-04", "-9.00", "Fee", "A1")], "91.00", "2026-06-01", "2026-06-10", number="77-9999"))
    w["C"] = earlier(w0, "FLC")
    w["R"] = earlier(w0, "FLR")
    prepared(w["R"])
    for k in "AMDFCR":
        coa_seed.NO_CHART.add(str(w[k]["bk"].cid))
        w[k]["token"] = signed_in(w[k])
    return w


# ---------------------------------------------------------------- the cases
def cases_of(w):
    """One case or more for each rule: the page, the button, what stands in the other fields, the field with its wrong value, the sentence and the right value."""
    a, m, d = w["A"], w["M"], w["D"]
    cases = []

    def case(rule, who, path, action, field, wrong, says, right, base=None, *, at=None, shown=None, **more):
        """shown: the name under which the page shows the field, when several values are typed at once; wrong and right: one value, or {field: value}."""
        cases.append({"rule": rule, "who": who, "path": path, "action": action, "field": shown or field, "wrong": wrong if isinstance(wrong, dict) else {field: wrong},
                      "right": right if isinstance(right, dict) else {field: right}, "says": says, "base": base or {}, "at": at, "add": [], **more})

    def record(kind, x):
        return f"/records?kind={kind}&id={x['id']}", f"/app/records/{kind}/save"

    # customers, suppliers, products, sales taxes, look and texts
    alder = record("customers", a["alder"])
    case("F-468", "A", *alder, "name", "", "Enter a name.", "Alder Works Limited")
    case("F-469", "A", *alder, "email", "name@", "This is not an e-mail address. It has the form name@domain.", "pat@synthetic.invalid")
    case("F-470", "A", *alder, "phone", "555-010", "A phone number has 7 to 15 digits.", "(416) 555-0100")
    case("F-471", "A", *alder, "website", "www.synthetic.invalid", "The address begins with https://", "https://www.synthetic.invalid")
    case("F-472", "A", *alder, "bill_postal", "123", "The postal code has the form A1A 1A1.", "M5V 1A1")
    case("F-473", "A", *record("customers", a["maple"]), "currency", "USD", "The currency cannot change, because invoices exist in CAD. Add a second record.", "USD", right_path=alder[0])
    case("F-474", "A", *alder, "terms", "400", "Enter 0 to 365 days.", "45")
    case("F-475", "A", *record("products", a["repair"]), "price", "1.23456", "The price has at most 4 decimals.", "1.2345")
    case("F-476", "A", *record("products", a["repair"]), "income_account", "", "Choose where a sale of this product counts.", a["income"], {"cost_account": ""})
    case("F-477", "A", *record("taxes", a["eco"]), "rates_2_from", "2026-01-01", "A rate from this day exists already.", "2026-07-01", {"rates_2_rate": "9"})
    case("F-478", "A", *record("suppliers", a["birch"]), "gst_number", "12345", "This is not a GST/HST number. Example: 123456782RT0001", "123456782RT0001")
    case("F-494", "A", "/records?kind=look", "/app/records/look/logo", "logo", {}, "The picture has 10 by 10 pixels. Each side has 50 to 4,000.", {},
         files=[{"logo": {"name": "logo.png", "type": "image/png", "base64": picture(*size)}} for size in ((10, 10), (300, 100))])
    case("F-495", "A", "/records?kind=look", "/app/records/look/save", "colour", "#FFFF00", "This colour is too light to read on white paper.", "#1F4E79")

    # quotes, invoices, recurring invoices
    def draft(kind, x):
        return f"/sales?kind={kind}&id={x['id']}&edit=1", f"/app/sales/{kind}/save"

    inv, quote, plan = draft("invoices", a["draft"]), draft("quotes", a["quote"]), draft("plans", a["plan"])
    case("F-479", "A", *inv, "customer", "", "Choose a customer.", a["willow"]["id"])
    case("F-480", "A", *inv, "date", "2025-12-15", "The books of 2025 are not kept here. Choose a day from 2026-01-01.", "2026-07-09")
    case("F-481", "A", *quote, "until", "2026-07-01", "The quote would end before it begins.", "2026-08-01")
    case("F-482", "A", *inv, "due", "2026-07-01", "The due date is before the invoice date.", "2026-08-15")
    case("F-483", "A", *inv, "title", LONG, "At most 60 characters; 61 were typed.", "Signs for the shop")
    case("F-484", "A", *inv, "k1.description", "", "Describe what is sold. The CRA asks for it from $500 on.", "Design of two signs")
    case("F-485", "A", *inv, "k1.quantity", "-1", "The quantity is above 0. For money back use a credit note.", "2.5")
    case("F-486", "A", *inv, "k1.price", "-5", "The price is not below 0. Use the discount.", "250.00")
    case("F-487", "A", *quote, "k1.taxes", {"date": "2019-12-31", "until": ""}, "The company is registered for GST/HST from 2020-02-01.", {"date": "2026-07-10", "until": ""})
    case("F-488", "A", *inv, "k1.account", a["office"], "Choose an income account.", a["income"])
    case("F-489", "A", *inv, "discount", "999999.00", "The discount is higher than the subtotal.", "10.00", {"discount_kind": "AMOUNT"})
    case("F-490", "A", *quote, "deposit", "999999.00", "The deposit is higher than the total.", "100.00")
    case("F-491", "A", draft("invoices", a["ahead"])[0], "/app/sales/invoices/issue", "date", {}, "An invoice in USD cannot be dated after today, because its rate is not known yet.", {}, at="needs",
         right_path=draft("invoices", a["today"])[0])
    case("F-492", "A", f"/sales?kind=invoices&id={a['inv2']['id']}", "/app/sales/invoices/credit", "amount", "9999.00", "Only 565.00 of this invoice can still be credited.", "113.00",
         {"reason": "A part was not delivered", "day": "2026-07-10"})
    case("F-493", "A", *plan, "end_day", "2026-07-01", "The plan would end before its first invoice.", "2027-08-01", {"first": "2026-08-01", "end_kind": "DAY"})
    case("F-506", "A", *inv, "k1.tag", LONG, "At most 60 characters; 61 were typed.", "Shop")
    case("F-518", "A", *inv, "files", a["files"], "At most 10 files.", a["files"][:1])

    # payments, write-offs
    share = f"share.{a['inv1']['id']}"
    paid = {"day": "2026-07-10", "amount": "100.00", share: "100.00", "account": a["chequing"]}
    pay = (f"/payments?new=payment&customer={a['maple']['id']}&invoice={a['inv1']['id']}", "/app/payments/payment/record")
    case("F-496", "A", *pay, "day", "2026-07-11", "A payment cannot be in the future.", "2026-07-10", paid)
    case("F-497", "A", *pay, share, {"amount": "600.00", share: "600.00"}, "Only 565.00 is open.", {"amount": "100.00", share: "100.00"}, paid)
    case("F-498", "A", *pay, "account", a["office"], "Choose the account that received the money.", a["chequing"], paid)
    asked = ("reported", "arms_length", "uncollectable")
    case("F-499", "A", f"/payments?new=writeoff&invoice={a['inv3']['id']}", "/app/payments/writeoff/record", "reported", dict.fromkeys(asked), "Answer the three questions first.", dict.fromkeys(asked, "YES"),
         {"day": "2026-06-30", "why": "The customer is bankrupt"})

    # bills, transactions, accounts
    bill = (f"/bills?new=1&supplier={a['birch']['id']}", "/app/bills/hand/record")
    case("F-500", "A", *bill, "amount", "", "Enter the amount of the bill.", "113.00", {"day": "2026-07-02", "tax": "13.00", "k1.account": a["office"]})
    case("F-519", "A", *bill, "k2.amount", "70.00", "The lines add up to 190.00, the bill without GST/HST is 200.00. The difference is 10.00.", "80.00",
         {"day": "2026-07-03", "amount": "226.00", "tax": "26.00", "line": ["k1", "k2"], "k1.account": a["office"], "k1.amount": "120.00", "k2.account": a["travel"]}, at="m-lines", add=["k1.amount", "k2.account", "k2.amount"])

    def entry(kind):
        return f"/transactions?new={kind}", f"/app/entries/{kind}/record"

    spent = {"day": "2026-07-05", "account": a["chequing"], "what": "Parking", "k1.account": a["travel"]}
    case("F-501", "A", *entry("out"), "amount", "0", "Enter an amount above 0.00.", "25.00", spent)
    case("F-502", "A", *entry("move"), "to", a["chequing"], "Choose two different accounts.", money(a, "Corporate card"), {"day": "2026-07-05", "amount": "50.00", "account": a["chequing"]})
    owed = acc(a, "Accrued costs")
    case("F-503", "A", *entry("journal"), "k1.debit", "10.10", "Debit is 0.10 higher than credit.", "10.00",
         {"day": "2026-07-06", "what": "Cost not yet billed", "k1.account": a["office"], "k2.account": owed, "k2.credit": "10.00"}, at="m-lines")
    case("F-504", "A", *entry("journal"), "k1.rate", "", "Enter the rate and where it comes from.", {"k1.rate": "1.37", "k1.source": "OWN"},
         {"day": "2026-07-06", "what": "Cost in US dollars", "k1.account": a["office"], "k1.currency": "USD", "k1.foreign": "100.00", "k1.debit": "137.00", "k2.account": owed, "k2.credit": "137.00"})
    case("F-505", "A", *entry("out"), "k2.amount", "50.00", "The parts add up to 90.00, the amount is 100.00.", "60.00",
         {**spent, "day": "2026-07-07", "amount": "100.00", "line": ["k1", "k2"], "k1.amount": "40.00", "k2.account": a["office"]}, at="m-parts", add=["k1.amount", "k2.account", "k2.amount"])
    case("F-507", "A", f"/transactions?id={a['bus']['no']}", "/app/entries/out/void", "reason", "x", WHY, "Entered twice")
    case("F-508", "A", "/accounts?new=1", "/app/accounts/add", "code", "8810", "8810 is a cost code. The group is Income.", "8230", {"name": "Consulting abroad", "group": "INCOME"})
    case("F-520", "A", "/transactions?new=asset", "/app/entries/out/record", "k1.in_service", "", "Enter the first day of use.", "2026-07-08",
         {"day": "2026-07-08", "amount": "1500.00", "account": a["chequing"], "what": "Laptop", "k1.account": acc(a, "Computers"), "k1.class": "50", "k1.name": "Laptop"}, add=["k1.in_service", "k1.class", "k1.name"])

    # a file of a bank, the change to own books
    case("F-509", "F", "/bookkeeping", "/app/bankfiles/account", "account", "", "Choose an account of the list.", w["F"]["bk"].acct)
    case("F-510", "C", "/change", "/app/change/start", "first_day", "2026-02-01", "The next possible day is 2026-01-01.", "2026-01-01", {"books": "WAVE"})
    case("F-511", "R", "/change?edit=income", "/app/change/papers", "rows_1_day", "2026-01-05", "Enter a day before 2026-01-01.", "2025-12-01")

    # reports
    case("F-512", "A", "/reports?report=PROFIT_LOSS", None, "to", "2026-02-01", "The last day is before the first.", "2026-03-31", {"span": "DAYS", "from": "2026-03-01"}, has="from")
    case("F-521", "A", "/reports?part=inside&of=YEAR", "/app/inside/change", "sentences_1", "The sales rose by 1,234.56 in July.", "The number 1,234.56 is in no figure of this part.",
         "The company made its first sales in July.", {"then": "SAVE"})

    # several invoices at once
    case("F-515", "M", "/review?filter=finding&code=OTHER_BUYER", "/app/review/list", "reason", "", "Not done: write the reason why it is accepted as it is.", "Bought by a director for the company",
         {"mark": "ACCEPTED", "invoice": [f"{s}:{i}" for s, i in m["others"]]}, at="top", code="E-INVOICE-REASON")

    # dividends
    shares = {"pay_day": "2026-07-24", "sure": "YES", "class": "Common", "designation": "NOT_ELIGIBLE", "shares_1_number": "60", "shares_2_number": "40", "amount": "100.00"}
    new = ("/dividends", "/app/dividends/accept")
    case("F-514", "D", *new, "amount", "999999.00", f"At most {d['possible']} is possible today.", "100.00", shares)
    case("F-522", "D", *new, "class", LONG, "At most 60 characters; 61 were typed.", "Common", shares)
    case("F-523", "D", *new, "designation", "ELIGIBLE", "The CPA has entered no balance of the general rate income pool (GRIP). Choose: not eligible.", "NOT_ELIGIBLE", shares)
    case("F-525", "D", *new, "shares_2_number", "", "Enter the number of shares, or 0.", "40", shares)
    case("F-527", "D", *new, "sure", None, "Confirm that the assets could be sold for at least this value.", "YES", shares, at="m-sure")
    signed = {"declared": "2026-07-10", "source": d["resolution"], "pay_day": "2026-07-24"}
    case("F-524", "D", f"/dividends?id={d['plans'][0]}", "/app/dividends/declare", "pay_day", "2026-07-09", "The day of payment cannot lie before the day of the resolution.", "2026-07-24", signed)
    case("F-526", "D", f"/dividends?id={d['plans'][1]}", "/app/dividends/declare", "source", "", "Choose the file with the signed resolution.", d["resolution"], signed)
    return cases


def other_cases(w):
    """The rules whose wrong value does not come back as a refused form: a list of records is read, and its lines with a question are named; a row of the match stays where it is."""
    m = w["M"]
    seen = web(m, "invoice_press", fiscal_year=2026)
    rows = {x["key"]: (g["code"], x) for g in seen["groups"] if g["code"] != "READ" for x in g["rows"]}
    box = {"MATCHED": "pay", "OPEN": "open", "QUESTION": "ask"}
    office = next(x["account"] for x in seen["accounts"]["EXPENSE"] if x.get("name", x["account"]) == "Office")
    (one, larch), (two, rowan) = rows[m["larch"]], rows[m["rowan"]]
    assert "account" in larch["needs"] and rowan["needs"] == ["payment"] and len(rowan["candidates"]) == 2, (larch, rowan)
    lists = [{"file": {"name": "customers.csv", "type": "text/csv", "base64": base64.b64encode(f"Name,Email\n{name},pat@synthetic.invalid\n".encode()).decode()}} for name in ("Maple Works Ltd.", "Poplar Works Ltd.")]
    common = {"base": {}, "add": [], "at": "row", "action": "/app/match/confirm", "who": "M", "path": "/match?side=EXPENSE"}
    return [
        {"rule": "F-513", "who": "A", "path": "/records?kind=customers", "action": "/app/records/customers/file", "field": "file", "wrong": {}, "right": {}, "base": {}, "add": [], "at": "list", "files": lists,
         "says": "A record with this name exists already.", "status": (303, 302, 200)},
        {**common, "rule": "F-516", "field": f"a_{m['larch']}", "says": ACCOUNT, "code": "E-PRESS-ACCOUNT", "wrong": {box[one]: m["larch"], f"a_{m['larch']}": "", f"p_{m['larch']}": "OPEN"},
         "right": {box[one]: m["larch"], f"a_{m['larch']}": office, f"p_{m['larch']}": "OPEN"}},
        # the page sends no row without a payment; what a call without one gets is asked apart
        {**common, "rule": "F-517", "field": f"p_{m['rowan']}", "says": "Choose how this invoice was paid.", "code": "E-INPUT", "wrong": {box[two]: m["rowan"], f"p_{m['rowan']}": ""},
         "right": {box[two]: m["rowan"], f"p_{m['rowan']}": f"LINE:{rowan['candidates'][0]['token']}", **({f"n_{m['rowan']}": "The first of the two lines"} if two == "QUESTION" else {})},
         "direct": ("invoice_press_confirm", {"company_id": str(m["bk"].cid), "fiscal_year": 2026, "rows": [{"key": m["rowan"], "record_id": rowan["record_id"], "account": office, "seen": rowan["asks"]}]})},
    ]


# ---------------------------------------------------------------- one run of everything
def press(w, tmp, label, cases, which, langs, says=()):
    """The runner presses these buttons; {rule: {language: what came back}} and the sentences in the three languages."""
    def address(c):
        p = c.get("right_path", c["path"]) if which == "right" else c["path"]
        return f"/app/c/{w[c['who']]['bk'].cid}{p}{'&' if '?' in p else '?'}year=2026"

    b = w["inst"].sql("SELECT tfai_op_instance_binding()")[0][0]
    given, back = tmp / f"{label}.json", tmp / f"{label}-answers.json"
    given.write_text(json.dumps({"dsn": _uri(w["inst"].app_dsn()), "binding": b, "out": str(back), "says": list(says), "cases": [
        {"name": c["rule"], "token": w[c["who"]]["token"], "path": address(c), "set": {**c["base"], **c[which]}, "add": c["add"], "langs": list(langs), **({"action": c["action"]} if c["action"] else {}),
         **({"has": c["has"]} if c.get("has") else {}), **({"files": c["files"][0 if which == "wrong" else 1]} if c.get("files") else {})} for c in cases]}), encoding="utf-8")
    res = subprocess.run(["node", "--import", "./test/register.mjs", "test/field_rules.mjs", str(given)], cwd=WORKER, env=dict(os.environ), capture_output=True, text=True, timeout=900, check=False)
    assert res.returncode == 0, res.stdout[-3000:] + res.stderr[-5000:]
    r = json.loads(back.read_text(encoding="utf-8"))
    return {x["name"]: x["got"] for x in r["answers"]}, r["says"]


def called(w, c, got):
    """The same values when an AI sends them: the tool, the answer."""
    tool, values = c.get("direct") or next(((x["tool"], x["input"]) for x in got.get("calls", []) if refuses(x["answer"], c)), (None, None))
    return (tool, w["inst"].call(w[c["who"]]["bk"].owner, tool, **values)) if tool else (None, None)


@pytest.fixture(scope="module")
def ran(world, tmp_path_factory):
    w, inst, tmp = world, world["inst"], tmp_path_factory.mktemp("fields")
    cases = cases_of(w)
    others = other_cases(w)
    r = {"cases": {c["rule"]: c for c in cases + others}, "stored": {}}
    said = sorted({c["says"] for c in cases + others})
    start = prints(inst)
    r["wrong"], r["says"] = press(w, tmp, "wrong", cases, "wrong", LANGS, said)
    pages = prints(inst)
    r["stored"]["pages"] = changed(start, pages)
    r["called"] = {c["rule"]: called(w, c, r["wrong"][c["rule"]]["en"]) for c in cases}
    calls = prints(inst)
    r["stored"]["calls"] = changed(pages, calls)
    for c in others:  # each apart: what such a press may write down is named in its test
        before = prints(inst)
        got, _ = press(w, tmp, f"wrong-{c['rule']}", [c], "wrong", LANGS)
        after = prints(inst)
        r["stored"][c["rule"]] = changed(before, after)
        r["wrong"].update(got)
        r["called"][c["rule"]] = called(w, c, got[c["rule"]]["en"])
    r["right"], _ = press(w, tmp, "right", cases + others, "right", ("en",))
    return r


# ---------------------------------------------------------------- what has to hold
# 22.15
def test_every_field_rule_of_the_step_has_a_case(ran):
    with open(ROOT / "docs/design/TFAI_R1B_Field_Rule_Table.csv", encoding="utf-8-sig", newline="") as f:
        table = [x["Rule_ID"] for x in csv.DictReader(f) if re.fullmatch(r"F-\d+", x["Rule_ID"]) and int(x["Rule_ID"][2:]) >= 468]
    assert sorted(table) == RULES == sorted(ran["cases"])


# 22.15
@pytest.mark.parametrize("rule", RULES)
def test_a_wrong_value_comes_back_with_the_sentence_beside_its_field_in_three_languages(ran, rule):
    c, bad = ran["cases"][rule], []
    for lang in LANGS:
        got = ran["wrong"][rule][lang]
        if got.get("fault"):
            bad.append((lang, got["fault"]))
            continue
        if got["status"] not in c.get("status", (409,)):
            bad.append((lang, "status", got["status"], got["location"], [(x["tool"], short(x["answer"])) for x in got["calls"]]))
        if not c.get("direct") and not any(refuses(x["answer"], c) for x in got["calls"]):
            bad.append((lang, "answers", [(x["tool"], short(x["input"]), short(x["answer"])) for x in got["calls"]]))
        words = ran["says"][c["says"]][lang]
        if lang != "en" and (words == c["says"] or not re.search(r"[\u4e00-\u9fff]", words)):
            bad.append((lang, "no translation", words))
        where = beside(got["page"], c, words)
        if where:
            bad.append((lang, words, where))
    assert not bad, "\n".join(str(x)[:3000] for x in bad)


# 22.15
@pytest.mark.parametrize("rule", RULES)
def test_the_same_wrong_value_is_refused_when_an_ai_sends_it(ran, rule):
    c, (tool, answer) = ran["cases"][rule], ran["called"][rule]
    assert tool, "no answer of the page named the rule"
    # a step that only a person takes is refused before its values are looked at
    assert refuses(answer, c) or (answer.get("ok") is False and answer.get("code") in ("E-USER-ACTION-REQUIRED", "E-CONFIRM-PERSON")), (tool, short(answer))


# 22.15
def test_nothing_is_stored_by_a_wrong_value(ran):
    """A list of records that was read is kept with its questions; nothing of it is taken before a person says so. A press of the match keeps nothing of a row that stays."""
    assert ran["stored"] == {"pages": [], "calls": [], "F-513": ["tfai_trade_file"], "F-516": [], "F-517": []}


# 22.15
@pytest.mark.parametrize("rule", RULES)
def test_the_right_value_is_taken(ran, rule):
    got = ran["right"][rule]["en"]
    assert not got.get("fault"), got["fault"]
    answers = [(x["tool"], short(x["input"]), short(x["answer"])) for x in got["calls"]]
    assert got["status"] in (200, 302, 303), (got["status"], answers)
    c = ran["cases"][rule]
    assert not any(refuses(x["answer"], c) for x in got["calls"]) and any(x["answer"].get("ok") is True for x in got["calls"]), answers
