"""TFAI-DEC-NEXT-002, step 3 of the next version, K3: the data structure of the ledger (banking 0049; TFAI-NVR-002 OD-161). The books of a fiscal
year come from the outside ledger or are kept here (tfai_book, tfai_entry_post_do, tfai_book_row, tfai_book_balance); a person confirms the lines of
the statements once (tfai_line_confirm_list_do, tfai_line_confirm_do) and corrects a reading beside its original (tfai_line_correct_do); an entry of
the CPA counts once, in the ledger or beside it (tfai_adjustment_place); a report over a closed and an open year is taken for the open days
(tfai_ledger_open_days); the chart of accounts with its CRA codes (tfai_chart_open, tfai_chart_from_ledger, tfai_chart_account_set_do).
Isolated synthetic instances; every expected amount is worked out here by hand. Synthetic data only."""
import json
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .b19_world import Books
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp06_cpa import pdf_reading, record
from .test_wp13_invoices import buy, export, refused, run, sell, web
from .test_wp13_invoices import full as invoices
from .test_wp15_registers import made, paper, put
from .test_wp16_cpa import asks, calc, chart, sheets, tb
from .test_wui_folders import _functions, _head

NOW = datetime(2026, 5, 10, 15, tzinfo=timezone.utc)
GL = {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"}


def m(v):
    return int(D(v) * 100)


def no(w, q, *a):
    """What a statement of the database is refused with: (code, detail)."""
    with pytest.raises(psycopg.Error) as e:
        w["inst"].sql(q, a)
    d = e.value.diag
    return d.message_primary, json.loads(d.message_detail) if (d.message_detail or "").startswith('{"') else {}


def post(w, **p):
    """One entry of books that are kept here. No tool writes one before step 7: the function is asked directly."""
    return w["inst"].sql("SELECT tfai_entry_post_do(%s, %s, %s::jsonb)", [w["bk"].cid, w["bk"].owner["id"], json.dumps(p, default=str)])[0][0]


def no_post(w, **p):
    return no(w, "SELECT tfai_entry_post_do(%s, %s, %s::jsonb)", w["bk"].cid, w["bk"].owner["id"], json.dumps(p, default=str))


def dr(account, amount, **more):
    return {"account_id": account, "debit_minor": m(amount), **more}


def cr(account, amount, **more):
    return {"account_id": account, "credit_minor": m(amount), **more}


def year_id(w, end="2026-12-31"):
    return str(w["inst"].sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = %s AND status <> 'WITHDRAWN'", [w["bk"].cid, end])[0][0])


def lock(w, start, end, act="LOCK"):
    """A closed year. How it comes about has its own tests; what it refuses is asked here."""
    w["inst"].sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, %s, %s, %s, 'Synthetic', '{}', %s, now())", [w["bk"].cid, start, end, act, w["bk"].owner["id"]])


def bank(w, start, end, lines, opening, closing=None):
    """A statement of the chequing account; its answer. closing None: the one that adds up."""
    total = D(opening) + sum(D(a) for _, _, a in lines)
    _, st = csv_import(w["bk"], w["bk"].acct, start, end, lines, opening, closing or f"{total:.2f}")
    assert st["ok"], st
    return st


# ---------------------------------------------------------------- 1. books that are kept here
@pytest.fixture(scope="module")
def own(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "own")
    bk = Books(inst, "OWN")
    at(inst, NOW)
    w = {"inst": inst, "bk": bk}
    w["year"] = year_id(w)
    entry = dict(kind="JOURNAL", date="2026-02-01", description="Synthetic", lines=[])
    # the year has the books of the outside ledger until a person says otherwise, and then it takes no entry
    assert inst.sql("SELECT source FROM tfai_book WHERE company_id = %s AND period_id = %s", [bk.cid, w["year"]]) == [("WAVE",)]
    assert no_post(w, **dict(entry, lines=[dr(w["year"], "1.00"), cr(w["year"], "1.00")]))[0] == "E-BOOK-SOURCE"
    r = inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [bk.cid, bk.owner["id"], w["year"]])[0][0]
    assert (r["source"], r["outcome"]) == ("OWN", "RECORDED")
    w["a"] = dict(inst.sql("SELECT name, id::text FROM tfai_chart_account WHERE company_id = %s AND state = 'ACTIVE'", [bk.cid]))
    return w


def invoice(w, total="113.00", net="100.00", tax="13.00", day="2026-02-01", **more):
    a = w["a"]
    return post(w, kind="INVOICE", date=day, description="Invoice", lines=[dr(a["Customers owe us"], total), cr(a["Sales and services"], net), cr(a["HST and payroll deductions owed"], tax)], **more)


# R-104, R-015 (14.1, 14.4)
def test_an_entry_balances_in_whole_cents_and_keeps_every_version(own):
    a, inst, cid = own["a"], own["inst"], own["bk"].cid
    e = invoice(own)
    assert (e["version_no"], e["total_minor"], [(x["debit_minor"], x["credit_minor"]) for x in e["lines"]]) == (1, m("113.00"), [(11300, 0), (0, 10000), (0, 1300)])
    base = dict(kind="JOURNAL", date="2026-02-02", description="Synthetic")
    assert no_post(own, **base, lines=[dr(a["Cash"], "10.00"), cr(a["Office"], "9.99")]) == ("E-ENTRY-UNBALANCED", {"reason": "DEBIT_CREDIT"})
    assert no_post(own, **base, lines=[dr(a["Cash"], "10.00")]) == ("E-ENTRY-UNBALANCED", {"reason": "LINES"})
    assert no_post(own, **base, lines=[{"account_id": a["Cash"], "debit_minor": "10.5"}, cr(a["Office"], "10.50")])[0] == "E-INPUT-AMOUNT"
    # a foreign amount without its currency, its rate and where the rate comes from is refused
    assert "check constraint" in no_post(own, **base, lines=[dr(a["Cash"], "13.65", foreign_minor=1000, currency="USD"), cr(a["Office"], "13.65")])[0]
    ok = post(own, **base, lines=[dr(a["Cash"], "13.65", foreign_minor=1000, currency="USD", rate="1.365", rate_source="BANK_OF_CANADA"), cr(a["Office"], "13.65")])
    assert (ok["lines"][0]["foreign_minor"], ok["lines"][0]["rate"], ok["entry_no"]) == (1000, 1.365, e["entry_no"] + 1)
    # no day outside the years of the company
    assert no_post(own, **dict(base, date="2031-02-02"), lines=[dr(a["Cash"], "1.00"), cr(a["Office"], "1.00")])[0] == "E-PERIOD-NONE"
    # a change is a new version, asked for with the version that was seen and a reason
    new = [dr(a["Customers owe us"], "226.00"), cr(a["Sales and services"], "200.00"), cr(a["HST and payroll deductions owed"], "26.00")]
    change = dict(kind="INVOICE", date="2026-02-01", description="Invoice", lines=new, entry_no=e["entry_no"])
    assert no_post(own, **change, version_no=2, reason="Wrong quantity") == ("E-STATE-TRANSITION", {"version_no": 1})
    assert no_post(own, **change, version_no=1)[0].startswith("E-INPUT")
    e2 = post(own, **change, version_no=1, reason="Wrong quantity")
    assert (e2["entry_no"], e2["version_no"], e2["reason"], e2["total_minor"], e2["recorded_by_id"]) == (e["entry_no"], 2, "Wrong quantity", m("226.00"), own["bk"].owner["id"])
    assert inst.sql("SELECT version_no, total_minor FROM tfai_entry WHERE company_id = %s AND entry_no = %s ORDER BY 1", [cid, e["entry_no"]]) == [(1, 11300), (2, 22600)]
    # nobody changes or deletes a version, and nobody adds a line to it or an entry that does not balance, not even beside the function
    assert no(own, "UPDATE tfai_entry SET total_minor = 1 WHERE company_id = %s", cid)[0] == "E-IMMUTABLE"
    assert no(own, "DELETE FROM tfai_entry_line WHERE company_id = %s", cid)[0] == "E-IMMUTABLE"
    assert no(own, "INSERT INTO tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor) VALUES (%s, %s, 4, %s, 100)", cid, e2["entry_id"], a["Cash"])[0] == "E-ENTRY-UNBALANCED"
    # only the latest version is in the books; a cancelled entry leaves them and stays on record
    rows = lambda: inst.sql("SELECT sum(debit), sum(credit), count(*) FROM tfai_book_row(%s, '2026-02-01', '2026-02-01')", [cid])[0]  # noqa: E731
    assert rows() == (22600, 22600, 3)
    v = post(own, entry_no=e["entry_no"], version_no=2, void="true", reason="Sent twice")
    assert (v["state"], v["version_no"], rows()) == ("VOID", 3, (None, None, 0))
    assert no_post(own, entry_no=e["entry_no"], version_no=3, void="true", reason="Sent twice")[0] == "E-STATE-TRANSITION"
    log = inst.sql("SELECT action, detail ->> 'version_no' FROM tfai_audit_event WHERE company_id = %s AND subject_ref = %s ORDER BY id", [cid, f"entry:{e['entry_no']}"])
    assert log == [("ENTRY_POSTED", "1"), ("ENTRY_CHANGED", "2"), ("ENTRY_VOIDED", "3")]


# R-180 (14.10, 14.12)
def test_a_payment_belongs_to_its_invoice_and_never_closes_more_than_is_open(own):
    a, inst, cid = own["a"], own["inst"], own["bk"].cid
    inv = invoice(own, day="2026-02-03")["entry_no"]
    pay = lambda amount, day="2026-03-01", to=None, kind="PAYMENT", **more: dict(kind=kind, date=day, description="Payment", lines=[dr(a["Cash"], amount), cr(a["Customers owe us"], amount)],  # noqa: E731
                                                                                links=[{"entry_no": to or inv, "amount_minor": m(amount)}], **more)
    p1 = post(own, **pay("50.00"))
    left = lambda day: inst.sql("SELECT tfai_entry_open(%s, %s, %s)", [cid, inv, day])[0][0]  # noqa: E731
    assert [left(d) for d in ("2026-02-02", "2026-02-03", "2026-02-28", "2026-03-01")] == [0, 11300, 11300, 6300]
    assert no_post(own, **pay("63.01")) == ("E-LINK-AMOUNT", {"field": "links"})
    assert no_post(own, **pay("10.00", kind="JOURNAL")) == ("E-LINK-KIND", {"field": "links"})
    assert no_post(own, **pay("10.00", to=99999))[0] == "E-LINK-KIND"
    post(own, **dict(pay("63.00"), kind="CREDIT_NOTE"))
    assert left("2026-12-31") == 0
    # an invoice cannot become smaller than what already closed it
    small = [dr(a["Customers owe us"], "20.00"), cr(a["Sales and services"], "20.00")]
    assert no_post(own, kind="INVOICE", date="2026-02-03", description="Invoice", lines=small, entry_no=inv, version_no=1, reason="Wrong amount")[0] == "E-LINK-AMOUNT"
    # a payment that is cancelled opens the invoice again
    post(own, entry_no=p1["entry_no"], version_no=1, void="true", reason="Bounced")
    assert left("2026-12-31") == 5000


# R-180, R-196 (14.11, 14.13)
def test_one_paper_gives_one_entry_and_a_statement_line_counts_only_when_a_person_confirmed_it(own):
    a, inst, bk = own["a"], own["inst"], own["bk"]
    st = bank(own, "2026-01-01", "2026-01-31", [("2026-01-05", "SYNTHETIC SHOP", "-30.00"), ("2026-01-06", "SYNTHETIC FUEL", "-20.00")], "500.00")
    ids = [str(r[0]) for r in inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [st["statement_id"]])]
    cost = dict(kind="COST", date="2026-01-05", description="Shop", lines=[dr(a["Office"], "30.00"), cr(a["Chequing"], "30.00")], sources=[{"kind": "STATEMENT_LINE", "id": ids[0]}])
    assert no_post(own, **cost) == ("E-LINE-UNCONFIRMED", {"field": "sources"})
    assert web(own, "line_confirm", statements=[{"statement_id": st["statement_id"], "lines": mark(own, st["statement_id"])}])["lines"] == 1
    e = post(own, **cost)
    again = post(own, **dict(cost, kind="TRANSFER"))  # whatever the line is said to be for: it moves the bank once
    assert (e["outcome"], again["outcome"], again["entry_no"]) == ("RECORDED", "UNCHANGED", e["entry_no"])
    assert no_post(own, **dict(cost, sources=[{"kind": "STATEMENT_LINE", "id": ids[1]}]))[0] == "E-LINE-UNCONFIRMED"
    assert no_post(own, **dict(cost, sources=[{"kind": "SOURCE_FILE", "id": ids[1]}])) == ("E-NOT-FOUND", {"field": "sources"})
    # a line that is booked is not corrected to another amount under the entry
    assert refused(own, "line_correct", statement_id=st["statement_id"], reason="Read wrongly", lines=[{"line_no": 1, "version_no": 1, "amount": "31.00"}, {"line_no": 2, "version_no": 1, "amount": "19.00"}])[0] == "E-LINE-USED"
    assert bk.i.call(bk.owner, "line_confirm", company_id=bk.cid, statements=[{"statement_id": st["statement_id"], "lines": mark(own, st["statement_id"], 2)}])["code"] == "E-CONFIRM-PERSON"
    # another company of the same person sees nothing of it and may not use it
    assert inst.sql("SELECT count(*) FROM tfai_entry_source WHERE source_id = %s", [ids[0]]) == [(1,)]


# R-104, R-100 (14.3, 13.3)
def test_a_year_has_one_source_and_a_closed_year_takes_no_entry_even_from_inside(own):
    a, inst, cid = own["a"], own["inst"], own["bk"].cid
    if not inst.sql("SELECT 1 FROM tfai_entry WHERE company_id = %s LIMIT 1", [cid]):
        invoice(own)
    # the ledger's own report stays out of a year that is kept here
    src = inst.register(own["bk"].usr, cid, b"Account Code,Account,Debit,Credit\n1010,Chequing,5.00,\n4000,Revenue,,5.00\n,Total,,\n", "tb.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = inst.call(own["bk"].owner, "trial_balance_import", company_id=cid, source_id=src, as_of="2026-04-30", columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert (r["code"], r.get("reason")) == ("E-BOOK-SOURCE", "OWN_BOOKS"), r
    assert no(own, "SELECT tfai_book_source_set_do(%s, %s, %s, 'WAVE', 'Back to the outside ledger')", cid, own["bk"].owner["id"], own["year"]) == ("E-BOOK-SOURCE", {"reason": "YEAR_HAS_ROWS"})
    lines = [dr(a["Cash"], "1.00"), cr(a["Office"], "1.00")]
    e = post(own, kind="JOURNAL", date="2026-04-01", description="Synthetic", lines=lines)
    lock(own, "2026-01-01", "2026-12-31")
    try:
        assert no_post(own, kind="JOURNAL", date="2026-04-01", description="Synthetic", lines=lines)[0] == "E-YEAR-LOCKED"
        assert no_post(own, entry_no=e["entry_no"], version_no=1, void="true", reason="Synthetic")[0] == "E-YEAR-LOCKED"
        assert no(own, "INSERT INTO tfai_entry (company_id, entry_no, version_no, period_id, entry_date, kind, state, origin, description, line_count, total_minor, recorded_by_id, recorded_at) "
                       "VALUES (%s, 9000, 1, %s, '2026-04-01', 'JOURNAL', 'POSTED', 'PERSON', '', 2, 100, %s, now())", cid, own["year"], own["bk"].owner["id"])[0] == "E-YEAR-LOCKED"
    finally:
        lock(own, "2026-01-01", "2026-12-31", "UNLOCK")


# R-107, R-098 (14.6, 12.13)
def test_the_chart_keeps_every_state_of_an_account_and_a_used_one_is_archived_not_deleted(own):
    inst, cid, a = own["inst"], own["bk"].cid, own["a"]
    got = web(own, "chart_account_list")
    acc = {x["name"]: x for x in got["accounts"]}
    assert (acc["Insurance"]["gifi_code"], acc["Insurance"]["group"], acc["Insurance"]["gifi_version"], acc["Insurance"]["names"]["zh-Hans"]) == ("8690", "EXPENSE", "RC4088 Rev. 23", "保险费")
    # three accounts of the list have no code yet, and they are named; the account for what is not clear needs none
    assert {x["name"] for x in got["without_code"]} == {"Dividends declared, not yet paid", "Exchange differences", "Vehicle costs"}
    assert acc["Chequing"]["special"] == "BANK" and acc["Chequing"]["bank_account_id"] == own["bk"].acct
    # an account below another takes over its group and its code
    sub = web(own, "chart_account_set", name="Fire insurance", parent_id=a["Insurance"], reason="Own line in the reports")
    assert (sub["group"], sub["gifi_code"], sub["version_no"], sub["origin"]) == ("EXPENSE", "8690", 1, "PERSON")
    assert refused(own, "chart_account_set", name="fire INSURANCE", group="EXPENSE", reason="Twice") == ("E-ACCOUNT-NAME", "name")
    assert refused(own, "chart_account_set", name="Rent of tools", group="EXPENSE", gifi_code="1001", reason="A code of the assets") == ("E-INPUT", "gifi_code")
    ch = web(own, "chart_account_set", account_id=sub["account_id"], version_no=1, name="Fire and water insurance", reason="Name of the policy")
    assert ch["version_no"] == 2 and refused(own, "chart_account_set", account_id=sub["account_id"], version_no=1, name="Fire", reason="Old page")[0] == "E-STATE-TRANSITION"
    one = web(own, "chart_account_list", account_id=sub["account_id"])["versions"]
    assert [(v["version_no"], v["content"]["name"], v.get("reason")) for v in one] == [(2, "Fire and water insurance", "Name of the policy"), (1, "Fire insurance", "Own line in the reports")] and one[0]["changed_by_id"] == own["bk"].owner["id"]
    # used: another group is refused, deleting is refused, archiving keeps the entry and takes no new one
    post(own, kind="JOURNAL", date="2026-03-03", description="Policy", lines=[dr(sub["account_id"], "12.00"), cr(a["Cash"], "12.00")])
    assert refused(own, "chart_account_set", account_id=sub["account_id"], version_no=2, parent_id="", group="ASSET", gifi_code="1484", reason="Prepaid")[0] == "E-ACCOUNT-USED"
    assert no(own, "DELETE FROM tfai_chart_account WHERE id = %s", sub["account_id"])[0] == "E-IMMUTABLE"
    web(own, "chart_account_set", account_id=sub["account_id"], version_no=2, action="ARCHIVE", reason="Policy ended")
    assert no_post(own, kind="JOURNAL", date="2026-03-04", description="Policy", lines=[dr(sub["account_id"], "1.00"), cr(a["Cash"], "1.00")]) == ("E-ACCOUNT-ARCHIVED", {"row": 1})
    assert inst.sql("SELECT sum(debit) FROM tfai_book_row(%s, '2026-03-03', '2026-03-03') WHERE account_id = %s", [cid, sub["account_id"]]) == [(1200,)]
    assert refused(own, "chart_account_set", account_id=a["To be clarified"], version_no=1, action="ARCHIVE", reason="Not needed")[0] == "E-ACCOUNT-USED"
    # an AI proposes; the person decides in the web app
    r = inst.call(own["bk"].owner, "chart_account_set", company_id=cid, name="Parking", group="EXPENSE", reason="Seen on the statements")
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION", r
    assert not inst.sql("SELECT 1 FROM tfai_chart_account WHERE company_id = %s AND name = 'Parking'", [cid])


# ---------------------------------------------------------------- 2. the confirmation of the lines
@pytest.fixture(scope="module")
def lines(tmp_path_factory, bootstrapped):
    """January: 40 lines, three of them without a purpose. February: two lines. March does not add up. April is missing."""
    inst = world(tmp_path_factory, "lines")
    bk = Books(inst, "LIN")
    w = {"inst": inst, "bk": bk, "year": year_id({"inst": inst, "bk": bk})}
    inst.dok(bk.owner, "classification_rule_set", company_id=bk.cid, reason="Synthetic rules", rules=[{"contains": "OFFICE DEPOT", "direction": "OUT", "class": "OPERATING_EXPENSE"}])
    jan = [(f"2026-01-{2 + n % 28:02d}", f"OFFICE DEPOT {n}", "-1.00") for n in range(37)] + [("2026-01-30", f"MISC {n}", "-2.00") for n in range(3)]
    w["jan"] = bank(w, "2026-01-01", "2026-01-31", sorted(jan), "1000.00")["statement_id"]
    w["feb"] = bank(w, "2026-02-01", "2026-02-28", [("2026-02-03", "OFFICE DEPOT F", "-7.00"), ("2026-02-04", "OFFICE DEPOT G", "-3.00")], "957.00")["statement_id"]
    w["mar"] = bank(w, "2026-03-01", "2026-03-31", [("2026-03-05", "OFFICE DEPOT H", "-10.00"), ("2026-03-06", "OFFICE DEPOT I", "-5.00")], "947.00", "927.00")["statement_id"]
    for s in ("jan", "feb", "mar"):
        inst.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=w[s])
    at(inst, NOW)
    return w


def shown(w, **p):
    """The list as the page gets it, and the marks the page sends back."""
    r = web(w, "line_confirm_list", period_id=w["year"], **p)
    papers = dict(w["inst"].sql("SELECT id::text, jsonb_build_object('file_id', copy_file_id, 'name', original_filename) FROM tfai_source_record WHERE company_id = %s", [w["bk"].cid]))
    paper = {x["statement_id"]: x["source_id"] for x in r["statements"]}
    assert {paper[x["statement_id"]] for x in r["lines"]} <= set(r["originals"]) and all(papers[k] == v and v["file_id"] for k, v in r["originals"].items())  # R-043: the statement opens from its line
    marks = {}
    for x in r["lines"]:
        marks.setdefault(x["statement_id"], []).append(x["mark"])
    return r, [{"statement_id": s, "lines": " ".join(v)} for s, v in marks.items()]


def mark(w, statement, line_no=1):
    """The mark of one line, as the list shows it."""
    return next(x["mark"] for x in web(w, "line_confirm_list", statement_id=statement, state="ALL")["lines"] if x["line_no"] == line_no)


def counted(w, statement):
    return w["inst"].sql("SELECT count(*) FILTER (WHERE tfai_line_counts(company_id, id)), count(*) FROM tfai_txn_line WHERE statement_id = %s", [statement])[0]


# R-196, R-043 (11.17 to 11.19, 5.15)
def test_the_lines_shown_are_confirmed_once_and_nothing_else(lines):
    w, inst, bk = lines, lines["inst"], lines["bk"]
    r, _ = shown(w)
    acct = r["waiting"][0]
    assert (len(r["waiting"]), acct["account_id"], acct["statements"], acct["lines"], acct["in_minor"], acct["out_minor"], acct["to_clarify"]) == (1, bk.acct, 2, 42, 0, m("53.00"), 3)
    # what stays out stands above the list with its reason: the statement that does not add up, and the days no statement covers
    assert [(x["statement_id"], x["reason"]) for x in r["failed"]] == [(w["mar"], "BALANCE_MISMATCH")]
    assert [(x["account_id"], x["from"], x["to"]) for x in r["missing"]] == [(bk.acct, "2026-04-01", "2026-05-10")]
    assert not r["more"] and counted(w, w["jan"]) == (0, 40)
    # filtered to January; meanwhile somebody says what one of the lines is for
    r, marks = shown(w, **{"from": "2026-01-01", "to": "2026-01-31"})
    assert [len(x["lines"].split()) for x in marks] == [40] and r["waiting"][0]["lines"] == 40
    misc = next(x["line_id"] for x in r["lines"] if x["description"] == "MISC 1")
    inst.dok(bk.usr, "line_classify", company_id=bk.cid, line_id=misc, reason="A pen", **{"class": "OPERATING_EXPENSE"})
    no_ = inst.web_call(bk.owner, "line_confirm", company_id=bk.cid, statements=marks)
    assert (no_["code"], [x["line_id"] for x in no_["items"]]) == ("E-LINE-CHANGED", [misc]), no_
    assert counted(w, w["jan"]) == (1, 40)  # that press was the confirmation of its line, and of no other
    r, marks = shown(w, **{"from": "2026-01-01", "to": "2026-01-31"})
    assert misc not in {x["line_id"] for x in r["lines"]}
    # an AI, whoever it works for, is refused, and the refusal is on record
    before = inst.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'DENY_LINE_CONFIRM'", [bk.cid])[0][0]
    assert inst.call(bk.owner, "line_confirm", company_id=bk.cid, statements=marks)["code"] == "E-CONFIRM-PERSON"
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'DENY_LINE_CONFIRM'", [bk.cid])[0][0] == before + 1
    done = web(w, "line_confirm", statements=marks)
    assert (done["outcome"], done["lines"], done["statements"], done["already"], done["to_clarify"], done["accounts"]) == \
        ("RECORDED", 39, 1, 0, 2, [{"account_id": bk.acct, "currency": "CAD", "lines": 39, "in_minor": 0, "out_minor": m("41.00")}])
    assert (counted(w, w["jan"]), counted(w, w["feb"])) == ((40, 40), (0, 2))  # only the month that was shown
    again = web(w, "line_confirm", statements=marks)
    assert (again["outcome"], again["lines"], again["already"]) == ("UNCHANGED", 0, 39)
    # two devices at the same moment: each line is confirmed exactly once
    _, marks = shown(w)
    for u in (bk.owner, bk.usr):
        inst.web_session(u)
    with ThreadPoolExecutor(2) as pool:
        two = list(pool.map(lambda u: inst.web_call(u, "line_confirm", company_id=bk.cid, statements=marks), (bk.owner, bk.usr)))
    assert sorted(x["outcome"] for x in two) == ["RECORDED", "UNCHANGED"], two
    assert inst.sql("SELECT count(*), count(DISTINCT i.line_id) FROM tfai_line_confirmation_item i JOIN tfai_txn_line t ON t.id = i.line_id WHERE t.statement_id = %s", [w["feb"]]) == [(2, 2)]
    # the lines without a purpose stay "To be clarified", with the name and the time of the person who confirmed them
    r, _ = shown(w, state="ALL")
    clear = [x for x in r["lines"] if x["class"] == "UNRESOLVED"]
    assert sorted(x["description"] for x in clear) == ["MISC 0", "MISC 2"] and {(x["confirmation"]["basis"], x["confirmation"]["by_id"]) for x in clear} == {("PERSON", bk.owner["id"])}


# R-197 (11.20)
def test_only_a_statement_that_adds_up_is_confirmed_and_a_mark_is_checked(lines):
    w = lines
    assert refused(w, "line_confirm", statements=[{"statement_id": w["mar"], "lines": "1.1.1 2.1.1"}])[0] == "E-STATEMENT-CHECK"
    for bad in ([], [{"statement_id": w["feb"], "lines": ""}], [{"statement_id": w["feb"], "lines": "1.1"}], [{"statement_id": "x", "lines": "1.1.1"}]):
        assert refused(w, "line_confirm", statements=bad) == ("E-INPUT", "statements"), bad
    assert refused(w, "line_confirm", statements=[{"statement_id": w["bk"].cid, "lines": "1.1.1"}])[0] == "E-NOT-FOUND"
    # nobody writes a confirmation beside the function: neither a program nor a person who has no right in the company
    stranger = w["inst"].user("stranger-lines")
    for who in (None, stranger["id"]):
        assert no(w, "INSERT INTO tfai_line_confirmation (company_id, basis, statements, lines, shown, confirmed_by_id, confirmed_at) VALUES (%s, 'PERSON', 1, 1, '[]', %s, now())", w["bk"].cid, who)[0] == "E-CONFIRM-PERSON"
    assert no(w, "INSERT INTO tfai_line_confirmation (company_id, basis, statements, lines, shown, confirmed_at) VALUES (%s, 'BEFORE', 1, 1, '[]', now())", w["bk"].cid)[0] == "E-CONFIRM-PERSON"


# R-197 (11.21, 11.23)
def test_a_reading_is_corrected_beside_the_original_and_only_that_line_waits_again(lines):
    w, inst, bk = lines, lines["inst"], lines["bk"]
    # nothing is typed over an amount
    assert no(w, "UPDATE tfai_txn_line SET amount_minor = 1 WHERE statement_id = %s", w["mar"])[0] == "E-IMMUTABLE"
    # 10.00 was read, the paper says 15.00: with the correction the statement adds up, and its lines wait for their confirmation
    fix = {"line_no": 1, "version_no": 1, "amount": "15.00"}
    assert refused(w, "line_correct", statement_id=w["mar"], reason="ab", lines=[fix])[0] == "E-INPUT-TEXT"
    assert refused(w, "line_correct", statement_id=w["mar"], reason="Read wrongly", lines=[dict(fix, version_no=2)])[0] == "E-LINE-CHANGED"
    assert refused(w, "line_correct", statement_id=w["mar"], reason="Read wrongly", lines=[{"line_no": 1, "version_no": 1, "date": "2026-04-05"}]) == ("E-INPUT-DATE", "date")
    p = inst.call(bk.owner, "line_correct", company_id=bk.cid, statement_id=w["mar"], reason="Read wrongly", lines=[fix])
    assert p["outcome"] == "AWAITING_USER_CONFIRMATION" and counted(w, w["mar"]) == (0, 2), p
    r = web(w, "line_correct", statement_id=w["mar"], reason="Read wrongly", lines=[fix])
    assert (r["outcome"], r["lines"], r["balance_state"]) == ("RECORDED", 1, "BALANCED"), r
    assert inst.sql("SELECT computed_closing_minor, closing_minor FROM tfai_statement WHERE id = %s", [w["mar"]]) == [(m("927.00"), m("927.00"))]
    assert not inst.sql("SELECT 1 FROM tfai_exception WHERE subject_id = %s AND status = 'OPEN' AND code = 'BALANCE_MISMATCH'", [w["mar"]])
    r, marks = shown(w)
    assert not r["failed"] and r["waiting"][0]["lines"] == 2
    web(w, "line_confirm", statements=marks)
    assert counted(w, w["mar"]) == (2, 2)
    # a confirmed line is corrected: it waits again, the other stays confirmed, and both readings are shown
    web(w, "line_correct", statement_id=w["mar"], reason="The name on the paper", lines=[{"line_no": 2, "version_no": 1, "description": "OFFICE DEPOT NORTH"}])
    assert counted(w, w["mar"]) == (1, 2)
    r, marks = shown(w)
    assert [(x["description"], x["corrected"]) for x in r["lines"]] == [("OFFICE DEPOT NORTH", True)]
    h = web(w, "line_confirm_list", line_id=r["lines"][0]["line_id"])["versions"]
    assert [(v["version_no"], v["description"], v.get("reason"), "confirmation" in v) for v in h] == [(2, "OFFICE DEPOT NORTH", None, False), (1, "OFFICE DEPOT I", "The name on the paper", True)]
    # a statement that adds up stays so: one amount alone is refused, two that cancel each other are taken
    assert refused(w, "line_correct", statement_id=w["feb"], reason="Read wrongly", lines=[{"line_no": 1, "version_no": 1, "amount": "8.00"}])[0] == "E-STATEMENT-CHECK"
    r = web(w, "line_correct", statement_id=w["feb"], reason="Amounts exchanged", lines=[{"line_no": 1, "version_no": 1, "amount": "3.00"}, {"line_no": 2, "version_no": 1, "amount": "7.00"}])
    assert (r["lines"], r["balance_state"], counted(w, w["feb"])) == (2, "BALANCED", (0, 2))


# ---------------------------------------------------------------- 3. an entry of the CPA counts once
@pytest.fixture(scope="module")
def cpa(tmp_path_factory, bootstrapped):
    """The trial balance of the outside ledger with supplies of 100,000.00, and an entry of the CPA that takes 5,000.00 off."""
    w = made(tmp_path_factory, "place", **{"F-016": "2023-06-15"})
    w["day"] = datetime(2027, 3, 10, 15, tzinfo=timezone.utc)
    at(w["inst"], w["day"])
    chart(w)
    tb(w, "2026-12-31")
    w["src"], w["rec"] = pdf_reading(w["bk"], [("aje_1.date", "2026-12-31"), ("aje_1.description", "Prepaid supplies"), ("aje_1.line.1.account_code", "1200"), ("aje_1.line.1.debit", "5000.00"),
                                              ("aje_1.line.2.account_code", "5200"), ("aje_1.line.2.credit", "5000.00")], kind="OTHER", label="cpa-entry")
    r = record(w, locator="aje_1", kind="BOOK")
    assert r["ok"], r
    w["adj"] = w["inst"].sql("SELECT id::text FROM tfai_cpa_adjustment WHERE company_id = %s", [w["bk"].cid])[0][0]
    return w


def supplies(w):
    """What the paper of the trial balance says about 5200: the ledger, the CPA, both together; and what it says about the entry."""
    row = {x[0]: x for x in sheets(w, "TRIAL_BALANCE")["Trial balance"]}["5200"]
    return (row[5], row[7], row[8]), {x[5] for x in sheets(w, "ADJUSTMENTS")["CPA entries"]}


def later(w):
    w["day"] += timedelta(days=2)
    at(w["inst"], w["day"])


# R-178, R-073 (12.20 to 12.22, 8.12)
def test_an_entry_of_the_cpa_counts_once_before_and_after_it_is_in_the_ledger(cpa):
    w = cpa
    assert supplies(w) == ((m("100000.00"), m("-5000.00"), m("95000.00")), {"Not in the ledger yet"})
    later(w)
    tb(w, "2026-12-31", extra={"5200": "-5000", "1200": "5000"})  # the accountant entered it, and the report is read again
    assert supplies(w) == ((m("95000.00"), 0, m("95000.00")), {"In the ledger"})
    got = w["inst"].call(w["bk"].owner, "cpa_adjustment_list", company_id=w["bk"].cid)["adjustments"][0]
    assert (got["ledger"]["place"], got["ledger"]["basis"]) == ("IN_LEDGER", "TRIAL_BALANCE")
    later(w)
    tb(w, "2026-12-31", extra={"5200": "-5000", "1200": "5000", "5400": "10"})  # other work on the books: the entry is still there, and is not added a second time
    assert supplies(w) == ((m("95000.00"), 0, m("95000.00")), {"In the ledger"})
    # the amount changed: nobody guesses, a person looks at both, and the papers wait
    later(w)
    tb(w, "2026-12-31", extra={"5200": "-4000", "1200": "4000"})
    r = calc(w)
    assert (r["trial_balance"]["state"], r["state"]) == ("ADJUSTMENT_UNCLEAR", "CPA_CONFIRMATION_REQUIRED"), r["trial_balance"]
    assert [(q["code"], q["name"]) for q in r["questions"] if q["code"] == "ADJUSTMENT_UNCLEAR"] == [("ADJUSTMENT_UNCLEAR", "Prepaid supplies")]
    now = w["inst"].call(w["bk"].owner, "cpa_adjustment_list", company_id=w["bk"].cid)["adjustments"][0]["ledger"]
    assert (now["place"], now["why"]) == ("UNCLEAR", "BALANCE_CHANGED")
    p = w["inst"].call(w["bk"].owner, "adjustment_place_set", company_id=w["bk"].cid, adjustment_id=w["adj"], report_id=now["report_id"], place="IN_LEDGER", reason="Entered as 4,000.00")
    assert p["outcome"] == "AWAITING_USER_CONFIRMATION", p
    done = web(w, "adjustment_place_set", adjustment_id=w["adj"], report_id=now["report_id"], place="IN_LEDGER", reason="Entered as 4,000.00")
    assert (done["place"], done["basis"], done["outcome"]) == ("IN_LEDGER", "PERSON", "RECORDED")
    assert web(w, "adjustment_place_set", adjustment_id=w["adj"], report_id=now["report_id"], place="IN_LEDGER", reason="Entered as 4,000.00")["outcome"] == "UNCHANGED"
    assert supplies(w) == ((m("96000.00"), 0, m("96000.00")), {"In the ledger"})
    # what a person found in the ledger stays there in the reports after it
    later(w)
    tb(w, "2026-12-31", extra={"5200": "-4100", "1200": "4100"})
    assert supplies(w)[1] == {"In the ledger"}
    assert w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'ADJUSTMENT_PLACE_SET'", [w["bk"].cid]) == [(1,)]


def ledger(w, rows, start, end):
    text = f"Synthetic\nAccount Transactions (General Ledger)\nDate Range: {start} to {end}\n\nAccount Number,Date,Description,Debit,Credit\n" + "".join(f"{a},{d},{t},{x},{y}\n" for a, d, t, x, y in rows)
    return export(w, text, "GL_DETAIL", GL)


def pair(day, text, debit, credit, amount):
    return [(debit, day, text, amount, ""), (credit, day, text, "", amount)]


def outside_books(tmp_path_factory, label):
    """A company with the chart of its outside ledger, the clock after the end of its year."""
    w = made(tmp_path_factory, label, **{"F-016": "2023-06-15"})
    w["day"] = datetime(2027, 3, 10, 15, tzinfo=timezone.utc)
    at(w["inst"], w["day"])
    chart(w)
    return w


def given(w, key, text, debit, credit, amount):
    """An entry of the CPA for the last day of the year, recorded now; its id."""
    w["src"], w["rec"] = pdf_reading(w["bk"], [(f"{key}.date", "2026-12-31"), (f"{key}.description", text), (f"{key}.line.1.account_code", debit), (f"{key}.line.1.debit", amount), (f"{key}.line.2.account_code", credit), (f"{key}.line.2.credit", amount)],
                                     kind="OTHER", label="cpa-entry")
    r = record(w, locator=key, kind="BOOK")
    assert r["ok"], r
    return w["inst"].sql("SELECT id::text FROM tfai_cpa_adjustment WHERE company_id = %s AND locator = %s", [w["bk"].cid, key])[0][0]


def lies(w, adj):
    """Whether the ledger holds an entry of the CPA: (place, why or basis)."""
    x = {a["adjustment_id"]: a for a in w["inst"].call(w["bk"].owner, "cpa_adjustment_list", company_id=w["bk"].cid)["adjustments"]}[adj]
    w["report"], w["token"] = x["ledger"]["report_id"], x["correction"]["token"]
    return x["ledger"]["place"], x["ledger"].get("why", x["ledger"]["basis"])


def says(w, adj, place):
    lies(w, adj)
    r = web(w, "adjustment_place_set", adjustment_id=adj, report_id=w["report"], place=place, reason="Looked at both")
    assert (r["place"], r["basis"], r["outcome"]) == (place, "PERSON", "RECORDED"), r


# R-178 (12.20, 12.22)
def test_a_row_that_was_in_the_ledger_before_the_entry_is_a_question_and_no_answer(tmp_path_factory, bootstrapped):
    w = outside_books(tmp_path_factory, "older")
    last = "2026-12-31"
    rows = pair(last, "Count of the stock", "1200", "5200", "5000.00") + pair(last, "Interest of the bank", "1200", "4200", "300.00")
    ledger(w, rows, "2026-01-01", last)
    tb(w, last)
    # the CPA gives an entry with the same day, accounts and amount: it may be that row or another booking. A person is asked, the calculation waits, and the entry is in no figure as if it were clear
    later(w)
    first = given(w, "aje_1", "Prepaid supplies", "1200", "5200", "5000.00")
    assert lies(w, first) == ("UNCLEAR", "ROW_OLDER")
    c = calc(w)
    assert (c["trial_balance"]["state"], c["state"], asks(c, "ADJUSTMENT_UNCLEAR")) == ("ADJUSTMENT_UNCLEAR", "CPA_CONFIRMATION_REQUIRED", [("ADJUSTMENT_UNCLEAR", "Prepaid supplies")]), c["trial_balance"]
    assert supplies(w) == ((m("100000.00"), 0, m("100000.00")), {"To be clarified"})
    says(w, first, "NOT_IN_LEDGER")
    beside = ((m("100000.00"), m("-5000.00"), m("95000.00")), {"Not in the ledger yet"})
    assert supplies(w) == beside
    # newer reports with that row and other work: the answer stands, for the general ledger as for the trial balance
    later(w)
    rows += pair("2026-11-05", "Lakeside Cafe", "5400", "1010", "10.00")
    ledger(w, rows, "2026-01-01", last)
    tb(w, last, extra={"5400": "10"})
    assert supplies(w) == beside and not asks(calc(w), "ADJUSTMENT_UNCLEAR")
    assert w["inst"].sql("SELECT tfai_adjustment_place(a.company_id, a, r.id) ->> 'place' FROM tfai_cpa_adjustment a JOIN tfai_ledger_report r ON r.company_id = a.company_id AND r.kind = 'GL_DETAIL' WHERE a.id = %s ORDER BY r.seq DESC LIMIT 1", [first]) == [("NOT_IN_LEDGER",)]
    # two more entries: one with an equal row on file, one without
    later(w)
    second, third = given(w, "aje_2", "Accrued interest", "1200", "4200", "300.00"), given(w, "aje_3", "Late donation", "5500", "1200", "70.00")
    assert (lies(w, third), lies(w, second)) == (("NOT_IN_LEDGER", "GENERAL_LEDGER"), ("UNCLEAR", "ROW_OLDER"))
    mark = f"Accrued interest {w['token']}"
    # the accountant enters the first, and the second with its reference but a wrong amount: two equal rows, and a reference that does not fit, are questions
    later(w)
    rows += pair(last, "Prepaid supplies", "1200", "5200", "5000.00")
    ledger(w, rows + pair(last, mark, "1200", "4200", "250.00"), "2026-01-01", last)
    tb(w, last, extra={"5400": "10", "5200": "-5000", "1200": "5250", "4200": "-250"})
    assert (lies(w, first), lies(w, second)) == (("UNCLEAR", "TWICE"), ("UNCLEAR", "AMOUNT_DIFFERS"))
    says(w, first, "IN_LEDGER")
    # corrected, and the third entered: the reference fits, and a row that came after the entry is the entry
    later(w)
    ledger(w, rows + pair(last, mark, "1200", "4200", "300.00") + pair(last, "Late donation", "5500", "1200", "70.00"), "2026-01-01", last)
    tb(w, last, extra={"5400": "10", "5200": "-5000", "1200": "5230", "4200": "-300", "5500": "70"})
    assert [lies(w, x) for x in (first, second, third)] == [("IN_LEDGER", "PERSON"), ("IN_LEDGER", "GENERAL_LEDGER"), ("IN_LEDGER", "GENERAL_LEDGER")]
    assert supplies(w) == ((m("95000.00"), 0, m("95000.00")), {"In the ledger"})


# R-178 (12.20, 12.22)
def test_a_balance_that_moved_before_the_entry_is_a_question_and_the_newest_answer_of_a_person_stands(tmp_path_factory, bootstrapped):
    w = outside_books(tmp_path_factory, "moved")
    last = "2026-12-31"
    tb(w, last)
    later(w)
    tb(w, last, extra={"5200": "-100", "1200": "100"})  # something was booked, and only then the CPA gives an entry of the same amounts
    later(w)
    adj = given(w, "aje_1", "Prepaid supplies", "1200", "5200", "100.00")
    assert lies(w, adj) == ("UNCLEAR", "BALANCE_OLDER")
    says(w, adj, "IN_LEDGER")
    inside, beside = ((m("99900.00"), 0, m("99900.00")), {"In the ledger"}), ((m("99900.00"), m("-100.00"), m("99800.00")), {"Not in the ledger yet"})
    assert supplies(w) == inside
    later(w)
    tb(w, last, extra={"5200": "-100", "1200": "100", "5400": "10"})
    assert supplies(w) == inside
    # the person finds that it was another booking: the first answer does not come back with the next report
    says(w, adj, "NOT_IN_LEDGER")
    assert supplies(w) == beside
    later(w)
    tb(w, last, extra={"5200": "-100", "1200": "100", "5400": "20"})
    assert supplies(w) == beside
    # the first general ledger comes after the entry: nothing shows how old its equal row is
    later(w)
    ledger(w, pair(last, "Count of the stock", "1200", "5200", "100.00"), "2026-01-01", last)
    assert lies(w, adj) == ("UNCLEAR", "ROW_AGE_UNKNOWN")
    says(w, adj, "NOT_IN_LEDGER")
    assert supplies(w) == beside
    # the balances move by exactly the entry after it was given: now it is in the ledger
    later(w)
    tb(w, last, extra={"5200": "-200", "1200": "200", "5400": "20"})
    assert lies(w, adj) == ("IN_LEDGER", "TRIAL_BALANCE") and supplies(w) == ((m("99800.00"), 0, m("99800.00")), {"In the ledger"})


# R-178 (12.22), round 2 of the review, B1
def test_after_not_in_the_ledger_a_booking_with_another_amount_is_a_question(tmp_path_factory, bootstrapped):
    w = outside_books(tmp_path_factory, "short")
    last = "2026-12-31"
    rows = pair(last, "Count of the stock", "1200", "5200", "5000.00")
    ledger(w, rows, "2026-01-01", last)
    tb(w, last)
    later(w)
    adj = given(w, "aje_1", "Prepaid supplies", "1200", "5200", "5000.00")
    says(w, adj, "NOT_IN_LEDGER")
    assert supplies(w) == ((m("100000.00"), m("-5000.00"), m("95000.00")), {"Not in the ledger yet"})
    # the accountant enters it without the reference and with 4,500.00: 5,000.00 on top of it would be 90,500.00
    later(w)
    ledger(w, rows + pair(last, "Supplies on hand", "1200", "5200", "4500.00"), "2026-01-01", last)
    tb(w, last, extra={"5200": "-4500", "1200": "4500"})
    assert lies(w, adj)[0] == "UNCLEAR", (lies(w, adj), supplies(w))
    assert calc(w)["state"] == "CPA_CONFIRMATION_REQUIRED" and supplies(w) == ((m("95500.00"), 0, m("95500.00")), {"To be clarified"})
    says(w, adj, "IN_LEDGER")
    assert supplies(w) == ((m("95500.00"), 0, m("95500.00")), {"In the ledger"})


# R-178 (12.22), round 2 of the review, B2
def test_the_row_a_person_rejected_does_not_overturn_the_answer(tmp_path_factory, bootstrapped):
    w = outside_books(tmp_path_factory, "reject")
    last = "2026-12-31"
    ledger(w, pair("2026-03-04", "Lakeside Cafe", "5400", "1010", "10.00"), "2026-01-01", last)
    later(w)
    adj = given(w, "aje_1", "Prepaid supplies", "1200", "5200", "5000.00")
    # another booking with the same day, accounts and amount; the trial balance is read first, the general ledger after it
    later(w)
    tb(w, last, extra={"5200": "-5000", "1200": "5000"})
    w["day"] += timedelta(hours=1)
    at(w["inst"], w["day"])
    ledger(w, pair("2026-03-04", "Lakeside Cafe", "5400", "1010", "10.00") + pair(last, "Count of the stock", "1200", "5200", "5000.00"), "2026-01-01", last)
    says(w, adj, "NOT_IN_LEDGER")
    beside = ((m("95000.00"), m("-5000.00"), m("90000.00")), {"Not in the ledger yet"})
    assert supplies(w) == beside
    later(w)
    tb(w, last, extra={"5200": "-5000", "1200": "5000", "5400": "10"})
    assert lies(w, adj)[0] == "NOT_IN_LEDGER", (lies(w, adj), supplies(w))
    assert supplies(w) == beside


# R-074 (8.13)
def test_a_report_over_a_closed_and_an_open_year_is_taken_for_the_open_days(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "span")
    at(w["inst"], datetime(2026, 7, 10, 15, tzinfo=timezone.utc))
    inst, cid = w["inst"], w["bk"].cid
    ledger(w, pair("2025-06-01", "Fee", "1010", "4000", "1000.00"), "2025-01-01", "2025-12-31")
    lock(w, "2025-01-01", "2025-12-31")
    rows = pair("2025-06-01", "Fee", "1010", "4000", "1000.00") + pair("2025-12-30", "Late", "1010", "4000", "7.00") + pair("2026-01-15", "Paper", "5200", "1010", "300.00")
    r = ledger(w, rows, "2025-01-01", "2026-03-31")
    rep = inst.sql("SELECT coverage_from::text, coverage_to::text, left_out FROM tfai_ledger_report WHERE company_id = %s AND kind = 'GL_DETAIL' ORDER BY seq DESC LIMIT 1", [cid])[0]
    assert rep[:2] == ("2026-01-01", "2026-03-31") and rep[2] == {"reason": "YEAR_CLOSED", "from": "2025-01-01", "to": "2026-03-31", "parts": [{"from": "2025-01-01", "to": "2025-12-31", "rows": 4}]}
    assert r["left_out"] == rep[2], r
    # the closed year keeps the rows it was closed with; the open one opens with what it closed with
    book = lambda end: {x[0]: x[1:] for x in inst.sql("SELECT b.account, b.opening, b.moved, b.closing FROM tfai_book_balance(%s, %s) b", [cid, year_id(w, end)])}  # noqa: E731
    old, new = book("2025-12-31"), book("2026-12-31")
    assert (old["Chequing"], old["Consulting revenue"]) == ((0, m("1000.00"), m("1000.00")), (0, m("-1000.00"), m("-1000.00"))), old
    assert (new["Chequing"], new["Office supplies"], new["Retained earnings"]) == ((m("1000.00"), m("-300.00"), m("700.00")), (0, m("300.00"), m("300.00")), (m("-1000.00"), 0, m("-1000.00"))), new
    assert sum(v[2] for v in new.values()) == 0
    # a report that lies in the closed year as a whole is refused as before
    src = inst.register(w["bk"].usr, cid, b"Synthetic\nAccount Transactions (General Ledger)\nDate Range: 2025-01-01 to 2025-12-31\n\nAccount Number,Date,Description,Debit,Credit\n1010,2025-06-01,Fee,9.00,\n4000,2025-06-01,Fee,,9.00\n",
                        "closed.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    assert inst.call(w["bk"].owner, "ledger_report_import", company_id=cid, source_id=src, kind="GL_DETAIL", columns=GL)["code"] == "E-YEAR-LOCKED"


# ---------------------------------------------------------------- 4. one year from both sources
# code, name, type, CRA code, balance on the first day (debit positive)
SAME = [("1010", "Chequing", "Asset", "1002", "20000.00"), ("1200", "Accounts receivable", "Asset", "1060", None), ("1400", "Term deposits", "Asset", "1180", "5000.00"), ("1500", "Equipment", "Asset", "1774", "3000.00"),
        ("1510", "Accumulated amortization", "Asset", "1775", "-1000.00"), ("2100", "Corporate card", "Liability", "2707", None), ("2210", "GST/HST", "Liability", "2680", None),
        ("2400", "Due to shareholder Pat", "Liability", "2780", "-500.00"), ("2600", "Equipment loan", "Liability", "3140", "-2000.00"), ("3100", "Common shares", "Equity", "3500", "-100.00"),
        ("3200", "Retained earnings", "Equity", "3600", "-24400.00"), ("3500", "Dividends declared", "Equity", "3700", None), ("4000", "Consulting revenue", "Income", "8000", None), ("4200", "Interest income", "Income", "8094", None),
        ("5200", "Office supplies", "Expense", "8810", None), ("5400", "Meals", "Expense", "8523", None), ("5600", "Amortization", "Expense", "8670", None)]
YEAR = [("2026-02-15", "Loan to Pat", {"2400": "600.00", "1010": "-600.00"}), ("2026-03-09", "Aspen Design A-1", {"5200": "1000.00", "2210": "130.00", "1010": "-1130.00"}),
        ("2026-03-20", "Repayment by Pat", {"1010": "800.00", "2400": "-800.00"}), ("2026-04-10", "Maple Computers M-300", {"1500": "1000.00", "2210": "130.00", "1010": "-1130.00"}),
        ("2026-05-02", "Invoice 3001 Acme Industrial", {"1200": "11300.00", "4000": "-10000.00", "2210": "-1300.00"}), ("2026-05-20", "Dividend Pat", {"3500": "900.00", "1010": "-900.00"}),
        ("2026-06-10", "Acme Industrial paid invoice 3001", {"1010": "11300.00", "1200": "-11300.00"}), ("2026-08-31", "Interest on the deposit", {"1010": "50.00", "4200": "-50.00"}),
        ("2026-11-05", "Lakeside Cafe", {"5400": "200.00", "1010": "-200.00"}), ("2026-12-31", "Amortization of the year", {"5600": "600.00", "1510": "-600.00"})]
# these do not read the books: the reconciliation comes in step 5, the other two list files
APART = {"RECONCILIATION_SUMMARY", "MISSING_DOCUMENTS", "EVIDENCE_INDEX"}


def sides(v):
    return (v, "") if D(v) > 0 else ("", f"{-D(v)}")


def outside(w, more="0.00"):
    """The year as the outside ledger exports it: the general ledger with what each account opened with, and the trial balance of its last day; more: office supplies on top."""
    at_start = [(c, "", "Starting Balance", *sides(v)) for c, _, _, _, v in SAME if v]
    year = YEAR + ([("2026-07-01", "Something else", {"5200": more, "1010": f"-{more}"})] if D(more) else [])
    ledger(w, at_start + [(c, day, text, *sides(v)) for day, text, amounts in year for c, v in amounts.items()], "2026-01-01", "2026-12-31")
    names, total = {c: n for c, n, *_ in SAME}, {c: D(v) for c, _, _, _, v in SAME if v}
    for _, _, amounts in year:
        for c, v in amounts.items():
            total[c] = total.get(c, D(0)) + D(v)
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{','.join(sides(str(v)))}\n" for c, v in sorted(total.items()) if v) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), f"trial balance {more}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of="2026-12-31", columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert r["ok"], r


def plain(x):
    """A result without the marks that say where the rows come from, and without the order of its lists."""
    if isinstance(x, dict):
        return {k: plain(v) for k, v in x.items() if k not in ("source_id", "report_id", "book", "basis")}
    return sorted((plain(v) for v in x), key=lambda v: json.dumps(v, sort_keys=True)) if isinstance(x, list) else x


def told(w):
    """What every report and paper of 2026, the calculation of the T2 draft, the registers and both comparisons of the invoices say."""
    ask = lambda call: w["inst"].sql(f"SELECT {call} FROM tfai_fiscal_period f WHERE f.id = %s", [w["year"]])[0][0]  # noqa: E731
    out = {}
    for report, fn in w["inst"].sql("SELECT report, fn FROM tfai_output_kinds() WHERE basis = 'FISCAL' AND fn <> '' ORDER BY 1"):
        spec = None if report in APART else ask(f"{fn}(f.company_id, 2026, f)")
        for s in (spec or {"sheets": []})["sheets"]:
            if s["name"] != "Ledger exports":  # the list of the files
                rows = [r[:4] + r[5:] for r in s["rows"]] if (report, s["name"]) == ("TRIAL_BALANCE", "Trial balance") else s["rows"]  # without the column that says where a code comes from
                out[report, s["name"]] = sorted(rows, key=json.dumps)
    out["T2"] = plain(ask("tfai_tax_calc(f.company_id, f)"))
    out["balances"] = sorted(w["inst"].sql("SELECT account_id::text, account, grp, gifi_code, opening, moved, adjusted, closing FROM tfai_book_balance(%s, %s)", [w["bk"].cid, w["year"]]))
    reg = web(w, "register_list", fiscal_year=2026)
    out["registers"] = plain({k: reg[k] for k in ("problems", "movements")})
    for side in ("EXPENSE", "INCOME"):
        got = invoices(w, side)
        out[side] = plain({k: got[k] for k in ("documents", "postings", "problems", "tie")})
    return out


def same(a, b):
    less = lambda x, y: [v for v in x if v not in y] if isinstance(x, list) and isinstance(y, list) else {k: v for k, v in x.items() if k not in y or y[k] != v} if isinstance(x, dict) and isinstance(y, dict) else x  # noqa: E731
    other = {str(k): (less(a.get(k), b.get(k)), less(b.get(k), a.get(k))) for k in a.keys() | b.keys() if k not in a or k not in b or a[k] != b[k]}
    assert not other, json.dumps(other, default=str)  # every difference at once: what only the first says, what only the second says


# R-104, R-001 (14.5, 14.8)
def test_one_year_gives_the_same_reports_and_papers_from_the_outside_ledger_and_from_the_books_kept_here(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "both", ledger=False, **{"F-016": "2023-06-15"})
    inst, bk, cid = w["inst"], w["bk"], w["bk"].cid
    at(inst, datetime(2027, 3, 10, 15, tzinfo=timezone.utc))
    w["year"] = year_id(w)
    export(w, "Chart of Accounts\nExported 2026-12-31\nAccount Number,Account Name,Type,Status,GIFI\n" + "".join(f"{c},{n},{t},Active,{g}\n" for c, n, t, g, _ in SAME), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"})
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=cid, reason="Synthetic reconciliation rules", rules={"tolerances": {}, "ledger_accounts": {bk.acct: "1010", w["card"]: "2100"}, "fx_rates": []})
    outside(w)
    # what the outside ledger sent stays a row with its account, day and amount; nothing is joined to an entry on a guess
    kept = inst.sql("SELECT entry_date::text, account, description, debit - credit FROM tfai_book_row(%s, '2026-01-01', '2026-12-31') WHERE origin = 'WAVE'", [cid])
    assert sorted(kept) == sorted((day, a, text, m(v)) for day, text, amounts in YEAR for a, v in amounts.items()) and inst.sql("SELECT count(*) FROM tfai_entry WHERE company_id = %s", [cid]) == [(0,)]
    # what both have in common: an entry of the CPA, three invoices, the registers and the answers for the T2
    w["src"], w["rec"] = pdf_reading(bk, [("aje_1.date", "2026-12-31"), ("aje_1.description", "Accrued interest"), ("aje_1.line.1.account_code", "1200"), ("aje_1.line.1.debit", "1000.00"),
                                          ("aje_1.line.2.account_code", "4200"), ("aje_1.line.2.credit", "1000.00")], kind="OTHER", label="cpa-entry")
    assert record(w, locator="aje_1", kind="BOOK")["ok"]
    buy(w, "Aspen Design", "1130.00", "2026-03-09", number="A-1", subtotal="1000.00", tax="130.00")
    buy(w, "Maple Computers", "1130.00", "2026-04-10", number="M-300", subtotal="1000.00", tax="130.00")
    sell(w, "Acme Industrial", "11300.00", "2026-05-02", "3001", tax="1300.00", subtotal="10000.00")
    put(w, "SHAREHOLDER", name="Pat Example", relation="SHAREHOLDER", account="2400", percent="100", shares="100 Common")
    put(w, "DIVIDEND", source=paper(w, "resolution.pdf"), declared="2026-05-20", paid="2026-05-20", recipient="Pat Example", amount="900.00", shares="100 Common", designation="NOT_ELIGIBLE")
    put(w, "INVESTMENT", source=paper(w, "deposit.pdf"), type="TERM_DEPOSIT", institution="Harbour Bank", name="Deposit", currency="CAD", bought="2025-09-01", cost="5000.00", account="1400")
    put(w, "LOAN", source=paper(w, "loan.pdf"), type="LOAN", party="Harbour Bank", currency="CAD", principal="2400.00", start="2025-12-01", rate="6", payment="200.00", every="MONTH", first_payment="2026-01-01", account="2600")
    put(w, "ASSET", source=paper(w, "invoice M-300.pdf"), name="Computer", category="COMPUTER", how="PURCHASE", acquired="2026-04-10", in_service="2026-04-10", cost="1000.00", tax_class="50", method="NONE", account="1500")
    put(w, "TAX_YEAR", **{"year_end": "2026-12-31", "ccpc": "YES", "associated": "NO", "psb": "NO", "establishments": "ONTARIO", "aaii": "0.00"})
    run(w, "EXPENSE"), run(w, "INCOME")
    first = told(w)
    # by hand, and that the comparison is about something
    tb_rows = {r[0]: r for r in first["TRIAL_BALANCE", "Trial balance"]}
    assert {c: r[-1] for c, r in tb_rows.items()} == {c: m(v) for c, v in {
        "1010": "28190.00", "1200": "1000.00", "1400": "5000.00", "1500": "4000.00", "1510": "-1600.00", "2210": "-1040.00", "2400": "-700.00", "2600": "-2000.00", "3100": "-100.00", "3200": "-24400.00", "3500": "900.00",
        "4000": "-10000.00", "4200": "-1050.00", "5200": "1000.00", "5400": "200.00", "5600": "600.00"}.items()}
    c = calc(w)
    # 9,250.00 with the entry of the CPA; amortization 600.00 and half of the meals 100.00 back; the computer 1,000.00 off
    assert (c["state"], c["net_income"]) == ("CALCULATED", m("8950.00")), c
    assert {k[0] for k in first if isinstance(k, tuple)} >= {"TRIAL_BALANCE", "GL_DETAIL", "T2_DRAFT", "ADJUSTMENTS", "MONTHLY_RESULTS", "SHAREHOLDER_ACCOUNTS", "DIVIDENDS", "INVESTMENTS", "LOANS", "FIXED_ASSETS", "EXPENSE_INVOICES", "INCOME_INVOICES"}
    assert len(first["GL_DETAIL", "General ledger"]) == sum(len(a) for _, _, a in YEAR) and {d["ledger"] for d in first["EXPENSE"]["documents"] + first["INCOME"]["documents"]} == {"MATCHED"}

    # the books of the year come from here now. A year with rows of the outside ledger does not change by itself
    assert no(w, "SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", cid, bk.owner["id"], w["year"]) == ("E-BOOK-SOURCE", {"reason": "YEAR_HAS_ROWS"})
    outside(w, more="77.00")  # and if an outside report ever reaches into such a year, as after a corrected first day, none of its figures counts
    account = dict(inst.sql("SELECT DISTINCT ON (source_key) source_name, account_id::text FROM tfai_account_match WHERE company_id = %s ORDER BY source_key, version_no DESC", [cid]))
    with psycopg.connect(inst.super_url(), autocommit=False) as db:
        db.execute("SET LOCAL session_replication_role = replica")
        db.execute("UPDATE tfai_book SET source = 'OWN', reason = 'The books are kept here', set_by_id = %s WHERE company_id = %s AND period_id = %s", [bk.owner["id"], cid, w["year"]])
        db.commit()
    inst.sql("SELECT tfai_chart_open(%s, %s)", [cid, bk.owner["id"]])
    assert inst.sql("SELECT tfai_tax_tb(f.company_id, f) ->> 'state', tfai_report_gl_detail(f.company_id, 2026, f) FROM tfai_fiscal_period f WHERE f.id = %s", [w["year"]]) == [("NO_TRIAL_BALANCE", None)]
    enter = lambda kind, day, text, amounts: post(w, kind=kind, date=day, description=text, lines=[(dr if D(v) > 0 else cr)(account[a], f"{abs(D(v))}") for a, v in amounts.items()])  # noqa: E731
    enter("OPENING", "2026-01-01", "Opening balances", {c: v for c, _, _, _, v in SAME if v})
    for entry in YEAR:
        enter("JOURNAL", *entry)
    run(w, "EXPENSE"), run(w, "INCOME")
    same(first, told(w))
    # and with nothing of the outside ledger on file at all, not even its chart of accounts
    with psycopg.connect(inst.super_url(), autocommit=False) as db:
        db.execute("SET LOCAL session_replication_role = replica")
        for table in ("tfai_ledger_detail_line", "tfai_ledger_report_line", "tfai_coa_line", "tfai_ledger_report"):
            db.execute(f"DELETE FROM {table} WHERE company_id = %s", [cid])
        db.commit()
    same(first, told(w))
    # while the year runs its trial balance says so, and no tax is worked out from it
    at(inst, datetime(2026, 12, 31, 15, tzinfo=timezone.utc))
    c = calc(w)
    assert (c["trial_balance"]["state"], c["state"], c["tax"]) == ("YEAR_RUNNING", "NO_TRIAL_BALANCE", []), c


# ---------------------------------------------------------------- 5. size, and the way back
# R-104, R-167 (14.7)
def test_twenty_thousand_lines_are_read_within_a_second(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "size")
    bk = Books(inst, "SIZ")
    w = {"inst": inst, "bk": bk}
    inst.sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [bk.cid, bk.owner["id"], year_id(w)])
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_entry (company_id, entry_no, version_no, period_id, entry_date, kind, state, origin, description, line_count, total_minor, recorded_by_id, recorded_at) "
                  "SELECT %s, n, 1, %s, date '2026-01-01' + n %% 360, 'COST', 'POSTED', 'PERSON', 'Synthetic', 2, 100, %s, now() FROM generate_series(1, 10000) n", [bk.cid, year_id(w), bk.owner["id"]])
        c.execute("INSERT INTO tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor, credit_minor) SELECT e.company_id, e.id, s.n, a.id, CASE s.n WHEN 1 THEN 100 ELSE 0 END, CASE s.n WHEN 2 THEN 100 ELSE 0 END "
                  "FROM tfai_entry e CROSS JOIN (VALUES (1, 'Office'), (2, 'Cash')) s (n, name) JOIN tfai_chart_account a ON a.company_id = e.company_id AND a.name = s.name WHERE e.company_id = %s", [bk.cid])
        c.commit()
    inst.sql("ANALYZE")
    t = time.monotonic()
    got = {x[0]: x[1] for x in inst.sql("SELECT account, closing FROM tfai_book_balance(%s, %s)", [bk.cid, year_id(w)])}
    spent = time.monotonic() - t
    assert got == {"Office": 1000000, "Cash": -1000000} and spent < 1, spent


# R-197 (11.22)
def test_the_ledger_goes_back_while_no_person_entered_anything_and_what_was_accepted_stays_accepted(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "back")
    bk = Books(inst, "BCK")
    w = {"inst": inst, "bk": bk}
    st = bank(w, "2026-01-01", "2026-01-31", [("2026-01-05", "SYNTHETIC SHOP", "-30.00"), ("2026-01-06", "SYNTHETIC FUEL", "-20.00")], "500.00")["statement_id"]
    tools = "SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t"
    now = _head(inst)
    here = (_functions(inst), inst.sql(tools))
    line = str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no LIMIT 1", [st])[0][0])
    inst.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=line, reason="Paper", **{"class": "OPERATING_EXPENSE"})  # the confirmation that came with it lies in the class
    inst.manage("migrate", "--database", "operator", "banking", "0048_two_roles")
    assert _head(inst) == 62 and inst.sql("SELECT to_regclass('tfai_entry'), to_regclass('tfai_line_confirmation')") == [(None, None)]
    assert not inst.sql("SELECT 1 FROM tfai_tool WHERE name = ANY ('{line_confirm,line_correct,chart_account_set}')")
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now and (_functions(inst), inst.sql(tools)) == here
    # the statements that were accepted before stay accepted, with the mark that no person confirmed their lines
    assert counted(w, st) == (2, 2) and inst.sql("SELECT basis, confirmed_by_id, lines FROM tfai_line_confirmation WHERE company_id = %s", [bk.cid]) == [("BEFORE", None, 2)]
    w["year"] = year_id(w)
    r, _ = shown(w, state="ALL")
    assert not r["waiting"] and {x["confirmation"]["basis"] for x in r["lines"]} == {"BEFORE"}
    # with something a person entered the migration stops and changes nothing; the later ones went back before it
    web(w, "chart_account_set", name="Parking", group="EXPENSE", reason="Own line in the reports")
    res = inst.manage("migrate", "--database", "operator", "banking", "0048_two_roles", check=False)
    assert res.returncode != 0 and "E-BOOK-HISTORY" in res.stdout + res.stderr and _head(inst) == 63
    assert inst.sql("SELECT count(*) FROM tfai_chart_account WHERE company_id = %s AND name = 'Parking'", [bk.cid]) == [(1,)]


def test_a_foreign_account_gets_an_account_of_its_own_without_a_guessed_code(own):
    """A bank account in another currency that comes later: the chart takes it over and asks a person for the code."""
    acct = new_account(own["bk"], "9900", currency="USD", name="US dollar account")
    own["inst"].sql("SELECT tfai_chart_open(%s, %s)", [own["bk"].cid, own["bk"].owner["id"]])
    got = web(own, "chart_account_list")
    x = next(a for a in got["accounts"] if a.get("bank_account_id") == acct)
    assert (x["name"], x["group"], x["currency"], x.get("gifi_code")) == ("US dollar account", "ASSET", "USD", None) and "US dollar account" in {a["name"] for a in got["without_code"]}
