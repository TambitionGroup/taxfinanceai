"""WP-13, K3: invoices (FU-47 to FU-50; TFAI-DEC-R1B-002; schema head 52). One synthetic company with a fiscal year of expense
and income invoices, its ledger exports, statements and ageing. Every expected figure is written here by hand; the control total
is added up a second time from the export itself. Synthetic data only."""
import json
import uuid
from decimal import Decimal as D

import psycopg
import pytest

from .b19_world import Books
from .test_wp01_settings import TAX, account, profile
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp05_supplier import doc, reading
from .test_wp03_dependency import val

Y = 2026
GST = "123456782RT0001"  # numbers of the synthetic suppliers
COA = [("1010", "Chequing", "Cash and Bank"), ("2100", "Corporate card", "Credit Card"), ("1200", "Accounts receivable", "Asset"), ("2000", "Accounts payable", "Liability"),
       ("2400", "Due to shareholder", "Liability"), ("2210", "GST/HST", "Liability"), ("5200", "Office supplies", "Operating Expense"), ("5300", "Software and services", "Operating Expense"),
       ("5400", "Meals", "Operating Expense"), ("5900", "Bank charges", "Operating Expense"), ("1500", "Computer equipment", "Asset"), ("4000", "Consulting revenue", "Income")]
# (date, description, {account: signed amount, debit positive}); every entry balances
BOOKS = [
    ("2026-03-05", "Northwind Office Supply", {"5200": "100.00", "2210": "13.00", "2100": "-113.00"}),
    ("2026-03-15", "Granite Legal INV-77", {"5300": "491.00", "2210": "65.00", "2000": "-556.00"}),
    ("2026-03-09", "Lakeside Cafe", {"5400": "42.60", "2210": "2.60", "2400": "-45.20"}),
    ("2026-04-02", "Maple Computers", {"5200": "1000.00", "2210": "130.00", "1010": "-1130.00"}),
    ("2026-04-12", "Cloudline subscription", {"5300": "137.50", "2100": "-137.50"}),
    ("2026-05-06", "Courier April", {"5200": "75.00", "2210": "9.75", "1010": "-84.75"}),
    ("2026-05-20", "Mystery vendor", {"5200": "200.00", "1010": "-200.00"}),
    ("2026-05-31", "Monthly fee", {"5900": "20.00", "1010": "-20.00"}),
    ("2026-06-01", "Quillworks print", {"5200": "70.00", "1010": "-70.00"}),
    ("2026-06-03", "Reversal Quillworks print", {"5200": "-70.00", "1010": "70.00"}),
    ("2026-03-31", "Invoice 2001 Acme Industrial", {"1200": "1130.00", "4000": "-1000.00", "2210": "-130.00"}),
    ("2026-04-30", "Invoice 2002 Bluewater LLC", {"1200": "2000.00", "4000": "-2000.00"}),
    ("2026-06-15", "Deposit unknown", {"1010": "300.00", "4000": "-300.00"}),
]


def books_csv(rows, only=None, start="2026-01-01", end="2026-12-31"):
    """A general ledger export: the rows of every account, or of the accounts named."""
    out = [f"Synthetic\nAccount Transactions (General Ledger)\nDate Range: {start} to {end}\n", "Account Number,Date,Description,Debit,Credit"]
    for code, _, _ in COA:
        if only and code not in only:
            continue
        for day, text, amounts in rows:
            if code in amounts and start <= day <= end:
                v = D(amounts[code])
                out.append(f"{code},{day},{text},{v if v > 0 else ''},{-v if v < 0 else ''}")
    return "\n".join(out) + "\n"


def export(w, text, kind, columns, **kw):
    i, bk = w["inst"], w["bk"]
    src = i.register(bk.usr, bk.cid, text.encode(), f"{kind.lower()}-{uuid.uuid4().hex[:6]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = i.call(bk.owner, "ledger_report_import", company_id=bk.cid, source_id=src, kind=kind, columns=columns, **kw)
    assert r["ok"], r
    return r


def gl(w, rows, **kw):
    return export(w, books_csv(rows, **kw), "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})


def buy(w, supplier, total, day, kind="RECEIPT", gst=GST, buyer="CO-INV Synthetic", currency="CAD", last4=None, confirm=True, **kw):
    v = doc(supplier, total, day, **kw)
    if gst:
        v.append(("supplier_gst_hst_number", gst))
    if buyer:
        v.append(("buyer", buyer))
    return reading(w["bk"], v, kind=kind, last4=last4, confirm=confirm, currency=currency)


def sell(w, customer, total, day, number, tax=None, subtotal=None, place="ON", own=True, confirm=True, **more):
    v = [("customer", customer), ("document_number", number), ("issue_date", day), ("total", total), ("customer_place", place)]
    v += [(k, x) for k, x in (("subtotal", subtotal), ("tax_amount", tax)) if x] + list(more.items())
    if own:
        v.append(("supplier_gst_hst_number", w["gst"]))
    return reading(w["bk"], v, kind="INVOICE", confirm=confirm)


def web(w, tool, **p):
    r = w["inst"].web_call(w["bk"].owner, tool, company_id=w["bk"].cid, **p)
    assert r.get("ok") is True, (tool, r)
    return r


def refused(w, tool, **p):
    r = w["inst"].web_call(w["bk"].owner, tool, company_id=w["bk"].cid, **p)
    assert r.get("ok") is False, (tool, r)
    return r["code"], r.get("field")


def run(w, side):
    r = web(w, "invoice_reconcile", fiscal_year=Y, side=side)["sides"][0]
    assert sum(r["tie"]["classes"].values()) == r["tie"]["ledger"]
    return r


def full(w, side):
    r = web(w, "invoice_list", fiscal_year=Y, side=side, details=True)["sides"][0]
    assert r["state"] == "CURRENT", r["state"]
    return r


def by(w, side):
    return {(d["party"], d["number"]): d for d in full(w, side)["documents"]}


def problems(r):
    return sorted((p["code"], p.get("party") or "", p.get("number") or "") for p in r["problems"])


def year_of_invoices(tmp_path_factory, label):
    inst = world(tmp_path_factory, label)
    bk = Books(inst, "INV")
    w = {"inst": inst, "bk": bk}
    # the settings with the company's GST/HST registration
    w["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card")
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": "CO-INV Synthetic"})
    w["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a} for a in now["content"]["accounts"]]
    content = dict(now["content"], profile=p, tax=dict(TAX), accounts=accounts)
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=content, unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    export(w, "Chart of Accounts\nExported 2026-06-30\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{n},{t},Active\n" for c, n, t in COA), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules", rules={
        "tolerances": {}, "ledger_accounts": {bk.acct: "1010", w["card"]: "2100"}, "fx_rates": []})
    inst.bank_rates(("USD", "2026-04-10", "1.3600"))
    gl(w, BOOKS)
    # the statements of the year: chequing and card
    out = [("2026-04-02", "MAPLE COMPUTERS 0091", "-1130.00"), ("2026-04-10", "GRANITE LEGAL LLP", "-565.00"), ("2026-04-20", "ACME INDUSTRIAL INV 2001", "1130.00"),
           ("2026-05-06", "SUMMIT COURIER", "-84.75"), ("2026-05-15", "BLUEWATER LLC", "800.00"), ("2026-05-20", "MYSTERY 77", "-200.00"), ("2026-05-31", "MONTHLY FEE", "-20.00"),
           ("2026-06-01", "QUILLWORKS", "-70.00"), ("2026-06-03", "QUILLWORKS REFUND", "70.00"), ("2026-06-15", "DEPOSIT", "300.00")]
    end = D("10000") + sum(D(a) for _, _, a in out)
    _, st = csv_import(bk, bk.acct, "2026-01-01", "2026-12-31", out, "10000.00", str(end))
    assert st["balance_state"] == "BALANCED", st
    _, st = csv_import(bk, w["card"], "2026-01-01", "2026-12-31", [("2026-03-06", "NORTHWIND OFFICE 0042", "-113.00"), ("2026-04-12", "CLOUDLINE.EXAMPLE", "-137.50")], "0.00", "250.50")
    assert st["balance_state"] == "BALANCED", st
    # expense invoices
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="R-1001", subtotal="100.00", tax="13.00", lines=[("Paper and toner", "100.00")])
    buy(w, "Granite Legal LLP", "565.00", "2026-03-15", kind="BILL", number="INV-77", subtotal="500.00", tax="65.00", lines=[("March advice", "500.00")], due_date="2026-04-14", buyer=None)
    buy(w, "Harbour Hardware", "30.00", "2026-03-11", number="H-5", gst=None, buyer=None)
    buy(w, "Lakeside Cafe", "45.20", "2026-03-09", number="C-88", subtotal="40.00", tax="5.20", paid_by="OWNER")
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="R-1001", subtotal="100.00", tax="13.00")  # the same receipt scanned again
    buy(w, "Maple Computers", "1130.00", "2026-04-02", number="M-300", subtotal="1000.00", tax="130.00", lines=[("Laptop", "1000.00")])
    buy(w, "Cloudline Inc", "100.00", "2026-04-11", number="CL-9", gst=None, currency="USD")
    buy(w, "Summit Courier", "56.50", "2026-04-08", number="S-1", subtotal="50.00", tax="6.50", kind="BILL", due_date="2026-05-08")
    buy(w, "Summit Courier", "28.25", "2026-04-22", number="S-2", subtotal="25.00", tax="3.25", kind="BILL", due_date="2026-05-22")
    buy(w, "Upper Signs", "118.00", "2026-06-10", number="U-1", subtotal="100.00", tax="18.00", gst=None)
    buy(w, "Birch Studio", "60.00", "2026-06-11", number="B-1", confirm=False)
    # income invoices
    sell(w, "Acme Industrial", "1130.00", "2026-03-31", "2001", tax="130.00", subtotal="1000.00")
    sell(w, "Bluewater LLC", "2000.00", "2026-04-30", "2002", place="US", due_date="2026-05-30")
    sell(w, "Cedar Clinic", "500.00", "2026-06-20", "2004", own=False, due_date="2026-07-20")
    return w


@pytest.fixture(scope="module")
def iw(tmp_path_factory, bootstrapped):
    return year_of_invoices(tmp_path_factory, "inv")


@pytest.mark.req("AP-010")
@pytest.mark.req("AP-011")
@pytest.mark.req("AP-005")
def test_one_command_registers_checks_and_reconciles_the_expense_invoices(iw):
    w = iw
    r = run(w, "EXPENSE")
    # the Home page counts them without a new check (FU-62)
    assert {"side": "EXPENSE", "fiscal_year": Y, "year_name": str(Y), "period_end": f"{Y}-12-31", "problems": len(r["problems"])} in web(w, "worklist")["overview"]["invoices"]
    assert problems(r) == [
        ("ASSET_OR_EXPENSE", "Maple Computers", "M-300"), ("DUPLICATE", "Northwind Office Supply", "R-1001"), ("LEDGER_DIFFERENCE", "Granite Legal LLP", "INV-77"),
        ("LEDGER_MISSING", "Harbour Hardware", "H-5"), ("LEDGER_MISSING", "Upper Signs", "U-1"), ("LEDGER_ONLY", "Mystery vendor", ""), ("NO_BUYER", "Granite Legal LLP", "INV-77"),
        ("NO_SUPPLIER_NUMBER", "Upper Signs", "U-1"), ("PAID_NO_LINE", "Harbour Hardware", "H-5"), ("PAID_NO_LINE", "Upper Signs", "U-1"), ("WRONG_RATE", "Upper Signs", "U-1")]
    # the reading nobody confirmed is counted, not reported; the control total is the cost and asset accounts of the export
    assert (r["counts"]["documents"], r["counts"]["unconfirmed"]) == (10, 1)
    cost = sum(D(v) for _, _, a in BOOKS for k, v in a.items() if k in ("5200", "5300", "5400", "5900", "1500"))
    assert r["tie"]["ledger"] == cost * 100 == 206610
    assert r["tie"]["classes"] == {"MATCHED": 135510, "DIFFERENCE": 49100, "LEDGER_ONLY": 20000, "NO_INVOICE_NEEDED": 2000, "REVERSED": 0}
    d = by(w, "EXPENSE")
    seen = {k[1]: (x["value"], x["itc"], x["ledger"], x["how"], x["payment"]) for k, x in d.items() if k[1] != "R-1001"}
    assert seen == {
        "INV-77": (56500, 0, "DIFFERENCE", "NUMBER", "PAID"),            # $500 or more without the buyer's name: no credit
        "C-88": (4520, 260, "MATCHED", "NAME", "OWNER_PAID"),            # a meal: half of 5.20
        "H-5": (3000, 0, "MISSING", None, "PAID_NO_LINE"),
        "M-300": (113000, 13000, "MATCHED", "NAME", "PAID"),
        "CL-9": (13750, 0, "MATCHED", "NAME", "PAID"),                   # USD 100.00: the amount the card settled, not the rate
        "S-1": (5650, 650, "MATCHED", "TOGETHER", "PAID"), "S-2": (2825, 325, "MATCHED", "TOGETHER", "PAID"),  # one bank line, one entry
        "U-1": (11800, 0, "MISSING", None, "PAID_NO_LINE")}
    assert next(p for p in r["problems"] if p["code"] == "LEDGER_DIFFERENCE")["diffs"] == ["AMOUNT"]
    twice = sorted((x["ledger"], x["payment"], x["itc"]) for x in full(w, "EXPENSE")["documents"] if x["number"] == "R-1001")
    assert twice == [("MATCHED", "PAID", 1300), ("NOT_NEEDED", "NOT_NEEDED", 0)]
    assert [t["code"] for t in r["tasks"]] == ["CHECK_REGISTRY"] and r["tasks"][0]["number"] == GST
    # the same records give the same run and no new report
    again = run(w, "EXPENSE")
    assert (again["run_id"], again["report"]) == (r["run_id"], r["report"]) and r["report"] == "09 Expense invoice register 2026 v1"


@pytest.mark.req("AR-001")
@pytest.mark.req("AR-004")
@pytest.mark.req("AR-008")
@pytest.mark.req("AP-010")
def test_parts_never_come_to_more_than_the_invoice(iw):
    """A second payment of the same customer that is for something else does not raise the value or the tax of the invoice."""
    a, b, c = (str(uuid.uuid4()) for _ in range(3))
    doc_ = {"id": a, "party": "Acme Industrial", "pkey": "ACMEINDUSTRIAL", "nkey": "2001", "issue": "2026-03-01", "due": "2026-03-31", "cur": "CAD", "total": 113000, "fx": 1, "dup": False, "owner_paid": False}
    row = lambda i, day, amt: {"id": i, "date": day, "descr": "ACME INDUSTRIAL PAYMENT", "cur": "CAD", "amt": amt, "fcur": None, "famt": None, "val": amt, "account": "x", "account_id": a}  # noqa: E731
    match = lambda lines, ans=(): iw["inst"].sql("SELECT tfai_invoice_match_bank('INCOME', %s, %s, %s)", [json.dumps([doc_]), json.dumps(lines), json.dumps(list(ans))])[0][0][a]  # noqa: E731
    m = match([row(b, "2026-04-02", 90000), row(c, "2026-05-10", 56500)])
    assert (m["how"], m["lines"], m["settled"], m["value"]) == ("PART", [b], 90000, None)
    m = match([row(b, "2026-04-02", 90000), row(c, "2026-05-10", 20000)])
    assert (m["how"], m["lines"], m["settled"], m["value"]) == ("PART", [b, c], 110000, None)
    # lines the user chose: the money above the invoice is not part of its value
    yes = [{"subject": f"DOC:{a}", "question": "BANK_LINE", "target": t, "answer": "ACCEPT"} for t in (b, c)]
    m = match([row(b, "2026-04-02", 90000), row(c, "2026-05-10", 56500)], yes)
    assert (m["how"], m["settled"], m["value"]) == ("ACCEPTED", 113000, 113000)


@pytest.mark.req("AR-008")
def test_the_income_invoices_are_checked_against_the_ledger_the_bank_and_their_own_numbers(iw):
    w = iw
    r = run(w, "INCOME")
    assert problems(r) == [("LEDGER_MISSING", "Cedar Clinic", "2004"), ("LEDGER_ONLY", "Deposit unknown", ""), ("NO_TAX_CHARGED", "Cedar Clinic", "2004"), ("NUMBER_GAP", "", "2003"),
                           ("OVERDUE", "Cedar Clinic", "2004"), ("PARTLY_PAID", "Bluewater LLC", "2002")]
    assert r["tie"] == {"ledger": 330000, "classes": {"MATCHED": 300000, "LEDGER_ONLY": 30000}}
    d = {k[1]: (x["ledger"], x["payment"], x["settled"], x["itc"]) for k, x in by(w, "INCOME").items()}
    assert d == {"2001": ("MATCHED", "PAID", 113000, None), "2002": ("MATCHED", "PARTLY_PAID", 80000, None), "2004": ("MISSING", "OVERDUE", None, None)}


def test_the_reports_hold_the_whole_year_and_their_sources(iw):
    w = iw
    run(w, "EXPENSE")
    spec = w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = 'EXPENSE_INVOICES' ORDER BY version_no DESC LIMIT 1", [w["bk"].cid])[0][0]
    sheets = {s["name"]: s for s in spec["sheets"]}
    assert list(sheets) == ["Summary", "Invoices", "Problems", "Ledger entries"] and len(sheets["Invoices"]["rows"]) == 10
    for s in spec["sheets"]:
        assert all(len(x) == len(s["columns"]) for x in s["rows"]), s["name"]
    net = [c["title"] for c in sheets["Ledger entries"]["columns"]].index("Net")
    assert sum(x[net] for x in sheets["Ledger entries"]["rows"]) == 206610
    assert ["Cost and assets in the ledger (control)", 10, 206610] in sheets["Summary"]["rows"]
    listed = web(w, "invoice_list", fiscal_year=Y, side="EXPENSE", details=True)  # R-043: the stored original of every invoice
    papers = dict(w["inst"].sql("SELECT id::text, jsonb_build_object('file_id', copy_file_id, 'name', original_filename) FROM tfai_source_record WHERE company_id = %s", [w["bk"].cid]))
    assert {d["source_id"] for d in listed["sides"][0]["documents"]} <= set(listed["originals"]) and all(papers[k] == v and v["file_id"] for k, v in listed["originals"].items())
    usd = next(x for x in sheets["Invoices"]["rows"] if x[1] == "Cloudline Inc")
    assert usd[4:8] == ["USD", "100.00", 13750, 0]
    assert {t["figure"] for t in spec["trace"]} >= {"Findings", "Ledger", "Payment", "Control"}


@pytest.mark.req("AP-012")
def test_answers_are_given_as_one_list_hold_for_later_runs_and_change_the_result(iw):
    w = iw
    i, bk = w["inst"], w["bk"]
    r = run(w, "EXPENSE")
    ids = {k[1]: "DOC:" + x["id"] for k, x in by(w, "EXPENSE").items()}
    of = ids.__getitem__
    mystery = next(p for p in r["problems"] if p["code"] == "LEDGER_ONLY")["subject"]
    answers = [{"subject": of("M-300"), "question": "KIND", "answer": "ASSET"},
               {"subject": of("H-5"), "question": "COST", "answer": "PERSONAL", "reason": "Bought for the house"},
               {"subject": of("S-1"), "question": "COST", "answer": "MIXED", "percent": "40"},
               {"subject": mystery, "question": "NO_INVOICE", "answer": "YES", "reason": "The shop gave none"},
               {"subject": "SUPPLIER:" + GST, "question": "REGISTRY", "answer": "REGISTERED"},
               {"subject": of("U-1"), "question": "FINDING", "target": "PAID_NO_LINE", "answer": "ACCEPT", "reason": "Paid in cash"}]
    call = dict(fiscal_year=Y, side="EXPENSE", answers=answers, reason="Checked with the documents")
    # an AI host only proposes; the user confirms the whole list once
    pend = i.call(bk.owner, "invoice_answer", company_id=bk.cid, **call)
    assert pend["outcome"] == "AWAITING_USER_CONFIRMATION" and run(w, "EXPENSE")["run_id"] == r["run_id"]
    i.dok(bk.owner, "invoice_answer", company_id=bk.cid, **call)
    r2 = web(w, "invoice_list", fiscal_year=Y, side="EXPENSE")["sides"][0]
    # private: nothing in the ledger is right, no credit; the asset now stands on the wrong account; the accepted finding is gone
    assert problems(r2) == [("DUPLICATE", "Northwind Office Supply", "R-1001"), ("LEDGER_DIFFERENCE", "Granite Legal LLP", "INV-77"), ("LEDGER_DIFFERENCE", "Maple Computers", "M-300"),
                            ("LEDGER_MISSING", "Upper Signs", "U-1"), ("NO_BUYER", "Granite Legal LLP", "INV-77"), ("NO_SUPPLIER_NUMBER", "Upper Signs", "U-1"),
                            ("PAID_NO_LINE", "Harbour Hardware", "H-5"), ("WRONG_RATE", "Upper Signs", "U-1")]
    assert r2["tasks"] == [] and r2["tie"]["classes"]["ANSWERED"] == 20000
    d = {k[1]: x for k, x in by(w, "EXPENSE").items()}
    assert (d["H-5"]["ledger"], d["M-300"]["diffs"], d["S-1"]["itc"]) == ("NOT_NEEDED", ["ACCOUNT"], 260)
    assert run(w, "EXPENSE")["run_id"] == r2["run_id"]
    # taken back: the finding is on the list again, the cost is the company's again
    back = web(w, "invoice_answer", fiscal_year=Y, side="EXPENSE", reason="Looked again", answers=[
        {"subject": of("U-1"), "question": "FINDING", "target": "PAID_NO_LINE", "answer": "REOPEN"}, {"subject": of("S-1"), "question": "COST", "answer": "COMPANY"},
        {"subject": of("H-5"), "question": "COST", "answer": "COMPANY"}])
    assert ("PAID_NO_LINE", "Upper Signs", "U-1") in problems(back) and ("LEDGER_MISSING", "Harbour Hardware", "H-5") in problems(back)
    # nothing is recorded when one answer of the list is wrong
    n = i.sql("SELECT count(*) FROM tfai_invoice_answer WHERE company_id = %s", [bk.cid])[0][0]
    good = {"subject": of("M-300"), "question": "KIND", "answer": "EXPENSE"}
    for bad, want in [({"subject": of("M-300"), "question": "KIND", "answer": "GIFT"}, ("E-INPUT", "answer")), ({"subject": "DOC:" + str(uuid.uuid4()), "question": "KIND", "answer": "ASSET"}, ("E-INVOICE-SUBJECT", "subject")),
                      ({"subject": of("M-300"), "question": "LEDGER", "target": "0" * 24, "answer": "ACCEPT"}, ("E-INVOICE-SUBJECT", "target")),
                      ({"subject": of("M-300"), "question": "COST", "answer": "MIXED", "percent": "140"}, ("E-INPUT-NUMBER", "percent")),
                      ({"subject": of("M-300"), "question": "FINDING", "target": "WRONG_RATE", "answer": "ACCEPT"}, ("E-INVOICE-SUBJECT", "subject")),
                      ({"subject": of("M-300"), "question": "INSTRUCTION", "answer": "INSTRUCTED"}, ("E-INPUT", "answer"))]:
        assert refused(w, "invoice_answer", fiscal_year=Y, side="EXPENSE", answers=[good, bad], reason="A list with one mistake") == want
    assert i.sql("SELECT count(*) FROM tfai_invoice_answer WHERE company_id = %s", [bk.cid])[0][0] == n


@pytest.mark.req("AP-012")
@pytest.mark.req("AR-010")
def test_a_correction_is_a_balanced_entry_and_only_the_next_export_closes_it(iw):
    w = iw
    i, bk = w["inst"], w["bk"]
    run(w, "EXPENSE")
    d = {k[1]: x for k, x in by(w, "EXPENSE").items()}
    fix = lambda n, **p: web(w, "invoice_correct", fiscal_year=Y, side="EXPENSE", document_id=d[n]["id"], **p)  # noqa: E731
    lines = lambda c: {(x["account"], x["side"]): x["amount"] for x in c["instructions"]["lines"]}  # noqa: E731
    # the bill at its own amount, against the bank on the day it was paid; the document supports no credit (no buyer), so the tax is cost
    ask = i.call(bk.owner, "invoice_correct", company_id=bk.cid, fiscal_year=Y, side="EXPENSE", document_id=d["INV-77"]["id"])
    assert ask["outcome"] == "AWAITING_USER_CONFIRMATION"
    c1 = fix("INV-77")
    assert lines(c1) == {("5300", "DEBIT"): "565.00", ("1010", "CREDIT"): "565.00"} and c1["instructions"]["entry_date"] == "2026-04-10"
    assert "Granite Legal INV-77" in c1["reason"] and "take that one out" in c1["reason"]
    c2 = fix("M-300")  # the asset account is the only one of its role
    assert lines(c2) == {("1500", "DEBIT"): "1000.00", ("2210", "DEBIT"): "130.00", ("1010", "CREDIT"): "1130.00"}
    # two cost accounts: the caller names one; a cost without a bank line goes against the payables
    assert refused(w, "invoice_correct", fiscal_year=Y, side="EXPENSE", document_id=d["H-5"]["id"]) == ("E-INVOICE-ACCOUNT", "account")
    assert refused(w, "invoice_correct", fiscal_year=Y, side="EXPENSE", document_id=d["H-5"]["id"], account="7777") == ("E-ACCOUNT-UNMAPPED", "account")
    c3 = fix("H-5", account="5200")
    assert lines(c3) == {("5200", "DEBIT"): "30.00", ("2000", "CREDIT"): "30.00"}
    for n in ("INV-77", "S-1"):  # one is on its way already, the other is right
        assert refused(w, "invoice_correct", fiscal_year=Y, side="EXPENSE", document_id=d[n]["id"])[0] == "E-STATE-TRANSITION"
    s = {k[1]: x["ledger"] for k, x in by(w, "EXPENSE").items()}
    assert (s["INV-77"], s["M-300"], s["H-5"]) == ("INSTRUCTED",) * 3
    # the user entered two of them; the wrong bill was reversed
    done = [x for x in BOOKS if x[1] != "Maple Computers"] + [
        ("2026-04-10", "Reversal Granite Legal INV-77", {"5300": "-491.00", "2210": "-65.00", "2000": "556.00"}),
        ("2026-04-10", f"Granite Legal {c1['token']}", {"5300": "565.00", "1010": "-565.00"}),
        ("2026-04-02", f"Maple laptop {c2['token']}", {"1500": "1000.00", "2210": "130.00", "1010": "-1130.00"})]
    gl(w, done)
    assert web(w, "invoice_list", fiscal_year=Y, side="EXPENSE")["sides"][0]["state"] == "STALE"
    r = run(w, "EXPENSE")
    d = {k[1]: x for k, x in by(w, "EXPENSE").items()}
    assert [(d[n]["ledger"], d[n]["how"]) for n in ("INV-77", "M-300", "H-5")] == [("MATCHED", "REFERENCE"), ("MATCHED", "REFERENCE"), ("INSTRUCTED", None)]
    assert r["tie"]["classes"]["REVERSED"] == 0 and not [p for p in problems(r) if p[0].startswith("LEDGER") and p[1] != "Upper Signs"]
    # a cancelled instruction brings the point back
    i.dok(bk.owner, "ledger_change_request", company_id=bk.cid, action="CANCEL", request_id=c3["request_id"], reason="The receipt is void")
    assert ("LEDGER_MISSING", "Harbour Hardware", "H-5") in problems(run(w, "EXPENSE"))


@pytest.mark.req("AR-009")
@pytest.mark.req("AR-011")
def test_the_ageing_is_compared_with_the_invoices_open_on_its_day(iw):
    w = iw
    export(w, "Accounts Receivable Aging\nAs of 2026-06-30\n\nCustomer,Invoice,Date,Total\nAcme Industrial,2001,2026-03-31,1130.00\nBluewater LLC,2002,2026-04-30,2000.00\nDogwood Dental,1999,2026-05-02,75.00\nTotal,,,3205.00\n",
           "AR_AGING", {"party": "Customer", "document": "Invoice", "date": "Date", "total": "Total"})
    r = run(w, "INCOME")
    age = sorted((p["code"], p["number"], p["amount"], p.get("open")) for p in r["problems"] if p["code"].startswith("AGEING"))
    assert r["ageing"] == {"as_of": "2026-06-30", "total": 320500}
    assert age == [("AGEING_AMOUNT", "2002", 200000, 120000), ("AGEING_MISSING", "2004", 50000, 50000), ("AGEING_NO_INVOICE", "1999", 7500, None), ("AGEING_PAID", "2001", 113000, 0)]


def test_the_account_roles_follow_the_names_and_the_user_can_set_them(iw):
    w = iw
    a = {x["account"]: (x["kind"], x["basis"]) for x in web(w, "invoice_list", fiscal_year=Y, details=True)["accounts"]}
    assert {k: v[0] for k, v in a.items()} == {"1010": "BANK", "2100": "BANK", "1200": "RECEIVABLE", "2000": "PAYABLE", "2400": "SHAREHOLDER", "2210": "TAX", "5200": "COST", "5300": "COST", "5400": "COST",
                                               "5900": "NO_INVOICE", "1500": "ASSET", "4000": "INCOME"}
    before = run(w, "EXPENSE")["tie"]
    web(w, "invoice_settings_set", kinds={"5900": "COST"}, names=["Synthetic Trading Name"], reason="The fees come with an invoice")
    r = run(w, "EXPENSE")
    assert r["tie"]["ledger"] == before["ledger"] and "NO_INVOICE_NEEDED" not in r["tie"]["classes"] and ("LEDGER_ONLY", "Monthly fee", "") in problems(r)
    assert refused(w, "invoice_settings_set", kinds={"9999": "COST"}, reason="No such account") == ("E-ACCOUNT-UNMAPPED", "kinds")
    assert refused(w, "invoice_settings_set", kinds={"5900": "FUN"}, reason="No such kind") == ("E-INPUT", "kinds")
    web(w, "invoice_settings_set", kinds={"5900": "AUTO"}, names=[], reason="Back to the rule")
    assert run(w, "EXPENSE")["tie"] == before


@pytest.mark.req("AR-005")
def test_the_tax_of_an_income_invoice_follows_the_place_of_the_customer(iw):
    w = iw
    sell(w, "Fir Forest Nova", "114.00", "2026-07-02", "2005", tax="14.00", subtotal="100.00", place="NS")   # 14 percent since 2025-04-01
    sell(w, "Gorse Alberta", "113.00", "2026-07-03", "2006", tax="13.00", subtotal="100.00", place="AB")     # 5 percent there
    sell(w, "Hazel Homes", "113.00", "2026-07-04", "2007", tax="13.00", subtotal="100.00", own=False)
    sell(w, "Iris Imports", "105.00", "2026-07-05", "2007", tax="5.00", subtotal="100.00", place="BC")       # a number used twice
    r = run(w, "INCOME")
    found = {x["party"]: [f["code"] for f in x["findings"]] for x in by(w, "INCOME").values()}
    assert (found["Fir Forest Nova"], found["Gorse Alberta"]) == ([], ["WRONG_RATE"])
    twice = {x["party"]: [f["code"] for f in x["findings"]] for x in full(w, "INCOME")["documents"] if x["number"] == "2007"}
    assert twice == {"Hazel Homes": ["NO_OWN_NUMBER"], "Iris Imports": ["DUPLICATE"]}
    assert ("NUMBER_GAP", "", "2003") in problems(r)


def test_a_tip_and_a_provincial_tax_are_part_of_the_total(iw):
    w = iw
    buy(w, "Juniper Grill", "66.45", "2026-07-08", number="J-1", subtotal="50.00", tax="2.50", other_tax_amount="4.95", tip_amount="9.00")
    buy(w, "Kiln Hardware", "66.45", "2026-07-08", number="K-1", subtotal="50.00", tax="2.50", tip_amount="9.00")  # 4.95 are not explained
    run(w, "EXPENSE")
    d = {k[1]: ([f["code"] for f in x["findings"]], x["itc"]) for k, x in by(w, "EXPENSE").items() if k[1] in ("J-1", "K-1")}
    assert d == {"J-1": ([], 125), "K-1": (["BAD_ARITHMETIC"], 0)}


def test_one_company_never_sees_the_invoices_of_another(iw):
    w = iw
    other = Books(w["inst"], "INV2")
    r = w["inst"].web_call(other.owner, "invoice_list", company_id=w["bk"].cid, fiscal_year=Y)
    assert r["ok"] is False
    mine = w["inst"].web_call(other.owner, "invoice_reconcile", company_id=other.cid, fiscal_year=Y)
    assert mine["ok"] and all(s["counts"]["documents"] == 0 and "report" not in s for s in mine["sides"])


def test_the_migration_goes_back_and_forward_and_refuses_while_an_answer_exists(iw):
    import psycopg

    from .test_wp12_desk import _functions, _head
    inst = iw["inst"]
    here = _functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")
    inst.forget_marks()
    inst.sql("DELETE FROM tfai_fx_rate")  # test only: the published rates have their own guard (tests/test_exchange_rates.py)
    with pytest.raises(Exception) as e:
        inst.manage("migrate", "--database", "operator", "banking", "0037_payroll")
    assert "E-INVOICE-HISTORY" in str(e.value) + str(getattr(e.value, "stderr", "")) + str(getattr(e.value, "output", "")) and _head(inst) == 52
    with psycopg.connect(inst.super_url(), autocommit=True) as c:  # test only: past the immutability triggers
        c.execute("SET session_replication_role = replica")
        for t in ("tfai_user_decision", "tfai_invoice_answer", "tfai_customer_invoice"):
            c.execute(f"DELETE FROM {t}")
    inst.manage("migrate", "--database", "operator", "banking", "0037_payroll")
    assert _head(inst) == 51 and inst.sql("SELECT count(*) FROM pg_class WHERE relname IN ('tfai_customer_invoice', 'tfai_invoice_setting', 'tfai_invoice_answer', 'tfai_invoice_run')") == [(0,)]
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name ~ '^invoice_'") == [(0,)]
    bk = iw["bk"]
    assert inst.ok(bk.owner, "output_list", company_id=bk.cid)["ok"]
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == 81 and (_functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")) == here
    inst.accept_all()
    inst.bank_rates(("USD", "2026-04-10", "1.3600"))


# ---------------------------------------------------------------- the check of a whole year (TFAI-DEC-R1C-001)
def test_the_check_buttons_list_only_what_does_not_agree_in_the_invoices_and_in_the_reports_of_the_ledger(iw):
    w = iw
    r = web(w, "year_check", what="INVOICES", fiscal_year=Y)
    both = [x for s in ("EXPENSE", "INCOME") for x in full(w, s)["problems"]]
    assert sorted((x["code"], x.get("party") or "", x.get("number") or "") for x in r["items"]) == sorted((x["code"], x.get("party") or "", x.get("number") or "") for x in both)
    assert r["compared"] == sum(full(w, s)["counts"]["documents"] for s in ("EXPENSE", "INCOME")) and r["open"] == len(both) > 0
    r = web(w, "year_check", what="LEDGER", fiscal_year=Y)
    # a line that stays open is in the run of every later month; it is listed once
    lines = [(x["account"], x["code"], x["party"], x.get("statement"), x.get("ledger")) for x in r["items"] if "account" in x]
    assert lines == [("Chequing", "BANK_ONLY", "ACME INDUSTRIAL INV 2001", 113000, None), ("Chequing", "BANK_ONLY", "BLUEWATER LLC", 80000, None)]
    assert {x["code"] for x in r["items"] if "side" in x} <= {"LEDGER_MISSING", "LEDGER_DIFFERENCE", "LEDGER_ONLY"} and ("LEDGER_DIFFERENCE", "INV-77") in [(x["code"], x.get("number")) for x in r["items"]]
    # an export covers no day after the one on which it was made: before the last day of the year December is named as a gap, not left out
    whole = w["inst"].sql("SELECT tfai_today() >= '2026-12-31'")[0][0]
    assert [(x["code"], x["account"], x["month"]) for x in r["gaps"] if x["code"] == "E-SNAPSHOT-NONE"] == ([] if whole else [("E-SNAPSHOT-NONE", "Chequing", "2026-12"), ("E-SNAPSHOT-NONE", "Corporate card", "2026-12")])
    seen = web(w, "check_list", what="LEDGER", fiscal_year=Y)
    assert seen["check"]["items"] == r["items"] and [c["what"] for c in seen["checks"]] == ["LEDGER"]
    assert len(web(w, "check_list")["checks"]) == 2


def test_a_report_of_the_ledger_is_accepted_or_waits_for_its_correction_and_stops_the_reports_of_the_year(iw):
    w = iw
    full_list = web(w, "ledger_papers", fiscal_year=Y)
    one = [r for r in full_list["reports"] if not r["newer"]][0]
    assert "mark" not in one and one["fiscal_year"] == Y and one["name"]
    got = web(w, "ledger_papers", report_id=one["report_id"])
    assert len(got["lines"]) == one["rows"] and got["lines"][0]["no"] == 1 and got["report"]["name"] == one["name"]
    assert web(w, "ledger_papers", report_id=one["report_id"], after_line=1)["lines"] == got["lines"][1:]
    assert refused(w, "ledger_mark", report_id=one["report_id"], mark="CORRECT") == ("E-INPUT-TEXT", "note")
    assert refused(w, "ledger_mark", report_id=one["report_id"], mark="REJECTED")[0] == "E-INPUT"
    assert web(w, "ledger_mark", report_id=one["report_id"], mark="CORRECT", note="Invoice INV-77 is entered twice.")["mark"] == "CORRECT"
    assert refused(w, "year_files", fiscal_year=Y, part="REPORTS")[0] == "E-LEDGER-CORRECTION"
    assert web(w, "ledger_mark", report_id=one["report_id"], mark="ACCEPTED")["mark"] == "ACCEPTED"
    assert web(w, "year_files", fiscal_year=Y, part="REPORTS")["reports"]


def lock_year(w, on=True):
    if not on:
        return w["inst"].sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [w["bk"].cid])
    w["inst"].sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2026-01-01', '2026-12-31', 'LOCK', '{}', %s, now())", [w["bk"].cid, w["bk"].owner["id"]])


def stored(w):
    """The numbers of the expense invoices in the stored check that the reports read."""
    return [x for x, in w["inst"].sql("SELECT d ->> 'number' FROM tfai_fiscal_period f, jsonb_array_elements((tfai_invoice_latest(f.company_id, 'EXPENSE', f.id)).result -> 'documents') d "
                                      "WHERE f.company_id = %s AND f.end_date = '2026-12-31' AND f.status <> 'WITHDRAWN'", [w["bk"].cid])]


def source_of(w, number):
    return w["inst"].sql("SELECT id::text, source_id::text, record_id::text FROM tfai_supplier_document WHERE company_id = %s AND document_number = %s ORDER BY issue_date LIMIT 1", [w["bk"].cid, number])[0]


def test_a_rejected_invoice_leaves_the_reports_at_once_and_comes_back_when_it_is_accepted(iw):
    w = iw
    run(w, "EXPENSE")
    assert "M-300" in stored(w)
    web(w, "output_request", report="EXPENSE_INVOICES", fiscal_year=Y)
    spec = "SELECT spec::text FROM tfai_output WHERE company_id = %s AND report = 'EXPENSE_INVOICES' ORDER BY version_no DESC LIMIT 1"
    assert "M-300" in w["inst"].sql(spec, [w["bk"].cid])[0][0]
    src = source_of(w, "M-300")[1]
    assert web(w, "invoice_mark", source_id=src, mark="REJECTED", note="A private purchase")["mark"] == "REJECTED"
    assert "M-300" not in stored(w)  # without another press of the button
    web(w, "output_request", report="EXPENSE_INVOICES", fiscal_year=Y)
    assert "M-300" not in w["inst"].sql(spec, [w["bk"].cid])[0][0]
    assert refused(w, "invoice_mark", source_id=src, mark="ACCEPTED")[0] == "E-REASON-MISSING"  # a decision changed needs its reason
    web(w, "invoice_mark", source_id=src, mark="ACCEPTED", reason="It was for the office")
    assert "M-300" in stored(w)


def test_the_files_of_the_year_are_made_from_the_invoices_as_they_are_now(iw):
    w = iw
    run(w, "EXPENSE")
    buy(w, "Elmwood Stationers", "22.60", "2026-07-02", number="E-41", subtotal="20.00", tax="2.60")
    assert "E-41" not in stored(w)
    web(w, "year_files", fiscal_year=Y, part="REPORTS")
    assert "E-41" in stored(w)


def test_a_locked_year_keeps_its_invoices_its_answers_and_its_figures(iw):
    w, inst, bk = iw, iw["inst"], iw["bk"]
    run(w, "EXPENSE")
    before = stored(w)
    did, src, rec = source_of(w, "S-2")
    lock_year(w)
    try:
        assert refused(w, "invoice_mark", source_id=src, mark="REJECTED", note="x")[0] == "E-YEAR-LOCKED"
        assert refused(w, "invoice_answer", fiscal_year=Y, side="EXPENSE", answers=[{"subject": "DOC:" + did, "question": "COST", "answer": "PERSONAL", "reason": "For the house"}])[0] == "E-YEAR-LOCKED"
        # a new reading of the same file that would carry the invoice into the next year
        values = doc("Summit Courier", "28.25", "2027-04-22", number="S-2", subtotal="25.00", tax="3.25") + [("supplier_gst_hst_number", GST)]
        copy = inst.sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]
        r = inst.call(bk.owner, "extraction_submit", company_id=bk.cid, source_id=src, copy_file_id=copy[0], host="claude", model="synthetic-model-1", observed_sha256=copy[1], supersedes_record_id=rec,
                      classification={"kind": "BILL", "evidence": ["supplier header", "document total"]}, values=[val(k, x, 10 + n) for n, (k, x) in enumerate(values)])
        assert (r["ok"], r["code"]) == (False, "E-YEAR-LOCKED")
        assert inst.sql("SELECT state FROM tfai_extraction_record WHERE id = %s", [rec]) == [("ACTIVE",)]
        # nothing that happens later changes the stored figures, and the list does not ask for a new check
        web(w, "invoice_reconcile", fiscal_year=Y, side="EXPENSE")
        assert stored(w) == before
        assert web(w, "invoice_list", fiscal_year=Y, side="EXPENSE")["sides"][0]["state"] != "STALE"
    finally:
        lock_year(w, False)



def test_a_later_report_never_replaces_the_days_of_a_locked_year(iw):
    w, inst, bk = iw, iw["inst"], iw["bk"]
    books = lambda: inst.sql("SELECT account, sum(debit), sum(credit), count(*) FROM tfai_invoice_gl(%s, '2026-01-01', '2026-12-31') GROUP BY 1 ORDER BY 1", [bk.cid])  # noqa: E731
    before = books()
    lock_year(w)
    try:
        inst.sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, '2027-07-15T15:00:00Z') ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at")
        def bring(start, name):
            text = books_csv([("2027-01-15", "JANUARY", {"1010": "-10.00", "5200": "10.00"})], start=start, end="2027-06-30")
            src = inst.register(bk.usr, bk.cid, text.encode(), name, "text/csv", kind="LEDGER_SNAPSHOT")
            with psycopg.connect(inst.super_url(), autocommit=True) as c:  # received on the day of the test clock
                c.execute("SET session_replication_role = replica")
                c.execute("UPDATE tfai_source_record SET uploaded_at = '2027-07-15T14:00:00Z' WHERE id = %s", [src])
            return inst.call(bk.owner, "ledger_report_import", company_id=bk.cid, source_id=src, kind="GL_DETAIL", columns={"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})
        r = bring("2026-07-01", "twelve-months.csv")  # its last day is in the open year: only the open days are taken, and the answer names the others
        assert r["ok"] and r["left_out"]["parts"] == [{"from": "2026-07-01", "to": "2026-12-31", "rows": 0}], r
        assert books() == before
        assert bring("2027-01-01", "open-year.csv")["ok"]
        with pytest.raises(psycopg.Error, match="E-YEAR-LOCKED"):  # a trip log over both years
            inst.sql("INSERT INTO tfai_mileage_report (company_id, source_id, basis, state, from_date, to_date, trips, findings, recorded_at) SELECT %s, id, 'FILE', 'READY', '2026-07-01', '2027-06-30', '[]', '[]', now() FROM tfai_source_record WHERE company_id = %s LIMIT 1", [bk.cid, bk.cid])
    finally:
        lock_year(w, False)
        inst.sql("DELETE FROM tfai_clock_override")


def test_a_loan_goes_on_in_the_open_year_and_the_locked_year_keeps_its_balance(iw):
    w, inst, bk = iw, iw["inst"], iw["bk"]
    inst.sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, '2027-07-15T15:00:00Z') ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at")
    base = {"type": "LOAN", "party": "Synthetic Bank", "currency": "CAD", "principal": "10000.00", "start": "2026-03-01", "rate": "5", "balance": "9000.00", "balance_day": "2026-12-31"}
    def entry(item=None, **v):
        return {"entries": [{"kind": "LOAN", "values": {**base, **v}, **({"item_id": item, "reason": "Statement of 2027"} if item else {})}]}
    def loans(day):  # the loans as the report of the year with this last day reads them
        return inst.sql("SELECT e.content ->> 'rate', tfai_register_loan_balance(e.content, %s) FROM tfai_register_at(%s, 'LOAN', %s) e", [day, bk.cid, day])
    try:
        web(w, "register_set", **entry())
        item = inst.sql("SELECT item_id::text FROM tfai_register_entry WHERE company_id = %s AND kind = 'LOAN'", [bk.cid])[0][0]
        assert loans("2026-12-31") == [("5", 900000)]
        inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2026-01-01', '2026-12-31', 'LOCK', '{}', %s, '2027-07-15T15:00:00Z')", [bk.cid, bk.owner["id"]])
        inst.sql("UPDATE tfai_clock_override SET at = '2027-07-16T15:00:00Z'")
        assert refused(w, "register_set", **entry(item, balance="8000.00", balance_day="2026-11-30"))[0] == "E-YEAR-LOCKED"
        assert refused(w, "register_set", **entry(item, start="2027-01-01"))[0] == "E-YEAR-LOCKED"
        web(w, "register_set", **entry(item, note="Renewed in 2027"))
        web(w, "register_set", **entry(item, balance="7000.00", balance_day="2027-06-30", rate="6"))
        assert loans("2026-12-31") == [("5", 900000)]
        assert loans("2027-12-31") == [("6", 700000)]
    finally:
        lock_year(w, False)
        inst.sql("DELETE FROM tfai_clock_override")


def test_an_account_without_any_statement_is_named_in_the_check_of_the_ledger(iw):
    w = iw
    new_account(w["bk"], "7788", kind="BANK", name="Second bank")
    r = web(w, "year_check", what="LEDGER", fiscal_year=Y)
    assert [g["account"] for g in r["gaps"] if g["code"] == "ACCOUNT_NO_STATEMENT"] == ["Second bank"]
