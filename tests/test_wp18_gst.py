"""WP-18, K3: GST/HST (FU-55 to FU-59; TFAI-DEC-R1B-002; schema head 54). Two synthetic companies: one files by the regular method,
the other by the Quick Method. Every expected figure is written here by hand; the figures of the Quick Method are the worked examples of
the CRA guide RC4058 (Al and Bob's Lumber Yard; ABC Shoe Store and XYZ). Synthetic data only."""
import json
import uuid
from datetime import datetime, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .b19_world import Books
from .test_wp01_settings import TAX, account, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp03_dependency import val
from .test_wp05_match import world
from .test_wp05_supplier import doc
from .test_wp12_desk import _functions, _head
from .test_wp13_invoices import COA, GST, Y, buy, export, full, gl, refused, run, sell, web

UTC = timezone.utc
GL = [("2026-03-05", "Northwind Office Supply", {"5200": "100.00", "2210": "13.00", "2100": "-113.00"}),
      ("2026-03-09", "Lakeside Cafe", {"5400": "42.60", "2210": "2.60", "2400": "-45.20"}),
      ("2026-03-15", "Granite Legal INV-77", {"5300": "565.00", "2000": "-565.00"}),
      ("2026-03-10", "Invoice 3001 Acme Industrial", {"1200": "11300.00", "4000": "-10000.00", "2210": "-1300.00"}),
      ("2026-02-20", "Invoice 3000 Cedar Clinic", {"1200": "500.00", "4000": "-500.00"}),
      ("2026-04-28", "GST return first quarter", {"2210": "1284.40", "1010": "-1284.40"}),
      ("2026-04-20", "Invoice 3002 Acme Industrial", {"1200": "1130.00", "4000": "-1000.00", "2210": "-130.00"}),
      ("2026-05-02", "Maple Computers", {"1500": "1000.00", "2210": "130.00", "1010": "-1130.00"})]


def registered(tmp_path_factory, label, basis="QUARTERLY"):
    inst = world(tmp_path_factory, label)
    bk = Books(inst, "INV")
    w = {"inst": inst, "bk": bk}
    w["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card")
    settings(w, basis)
    export(w, "Chart of Accounts\nExported 2026-06-30\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{n},{t},Active\n" for c, n, t in COA), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    return w


def settings(w, basis, **tax):
    inst, bk = w["inst"], w["bk"]
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": "CO-INV Synthetic"})
    w["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=dict(now["content"], profile=p, tax={k: x for k, x in {**TAX, "F-039": basis, **tax}.items() if x is not None}, accounts=accounts), unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])


def two_quarters(tmp_path_factory, label):
    w = registered(tmp_path_factory, label)
    bk = w["bk"]
    gl(w, GL)
    out = [("2026-03-30", "ACME INDUSTRIAL INV 3001", "11300.00"), ("2026-04-28", "RECEIVER GENERAL GST34 NETFILE", "-1284.40"), ("2026-05-02", "MAPLE COMPUTERS 0091", "-1130.00"),
           ("2026-05-29", "ACME INDUSTRIAL INV 3002", "1130.00"), ("2026-06-15", "RECEIVER GENERAL PAYROLL", "-900.00"), ("2026-08-14", "CANADA GST REFUND", "26.00")]
    _, st = csv_import(bk, bk.acct, "2026-01-01", "2026-12-31", out, "10000.00", str(D("10000") + sum(D(a) for _, _, a in out)))
    assert st["balance_state"] == "BALANCED", st
    csv_import(bk, w["card"], "2026-01-01", "2026-12-31", [("2026-03-06", "NORTHWIND OFFICE 0042", "-113.00")], "0.00", "113.00")
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="R-1001", subtotal="100.00", tax="13.00", lines=[("Paper and toner", "100.00")])
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="R-1001", subtotal="100.00", tax="13.00")  # the same receipt scanned again
    buy(w, "Lakeside Cafe", "45.20", "2026-03-09", number="C-88", subtotal="40.00", tax="5.20", paid_by="OWNER")
    buy(w, "Granite Legal LLP", "565.00", "2026-03-15", kind="BILL", number="INV-77", subtotal="500.00", tax="65.00", due_date="2026-04-14", buyer=None)
    buy(w, "Maple Computers", "1130.00", "2026-05-02", number="M-300", subtotal="1000.00", tax="130.00", lines=[("Laptop", "1000.00")])
    sell(w, "Cedar Clinic", "500.00", "2026-02-20", "3000", own=False)
    sell(w, "Acme Industrial", "11300.00", "2026-03-10", "3001", tax="1300.00", subtotal="10000.00")
    sell(w, "Acme Industrial", "1130.00", "2026-04-20", "3002", tax="130.00", subtotal="1000.00")
    return w


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    w = two_quarters(tmp_path_factory, "gstreg")
    at(w["inst"], datetime(2026, 4, 20, 15, tzinfo=UTC))
    return w


def spec(w, report):
    return w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = %s ORDER BY id DESC, version_no DESC LIMIT 1", [w["bk"].cid, report])


def newest(w, report, variant="", output=None):
    """The newest version; the versions are counted for each fiscal year, so a report made for two years needs the output."""
    r = w["inst"].sql("SELECT name, folder, spec FROM tfai_output WHERE company_id = %s AND report = %s AND variant = %s AND id = coalesce(%s, id) ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, report, variant, output])
    for s in r[0][2]["sheets"]:
        assert all(len(x) == len(s["columns"]) for x in s["rows"]), s["name"]
    return r[0][0], r[0][1], r[0][2], {s["name"]: s["rows"] for s in r[0][2]["sheets"]}


def codes(r):
    return sorted((p["code"], p.get("period_end")) for p in r["problems"])


def period(r, end):
    return next(p for p in r["periods"] if p["to"] == end)


def lines(r, *names):
    return tuple(r["lines"][n] for n in names)


@pytest.mark.req("TAX-006")
@pytest.mark.req("TAX-007")
def test_a_regular_return_holds_the_sales_and_only_the_supported_credits(rw):
    w = rw
    before = web(w, "gst_list", fiscal_year=Y)
    assert before["state"] == "READY" and before["registration"]["basis"] == "QUARTERLY" and before["methods"] == []
    assert [(p["from"], p["to"], p["due"], p["state"]) for p in before["periods"]] == [("2026-01-01", "2026-03-31", "2026-04-30", "TO_PREPARE"), ("2026-04-01", "2026-06-30", "2026-07-31", "RUNNING")]
    r = web(w, "gst_prepare")  # the oldest ended period without a return
    assert (r["from"], r["to"], r["due"], r["method"]) == ("2026-01-01", "2026-03-31", "2026-04-30", "REGULAR")
    # sales 10,000.00 and 500.00 without tax; tax 1,300.00; credits 13.00 and half of 5.20; the second scan and the bill without a buyer give none
    assert r["lines"] == {"101": 1050000, "103": 130000, "104": 0, "105": 130000, "106": 1560, "107": 0, "108": 1560, "109": 128440, "110": 0, "114": 0, "115": 128440}
    assert [(h["side"], h["party"], h["stake"]) for h in r["checks"]["held"]] == [("INCOME", "Cedar Clinic", 0), ("EXPENSE", "Granite Legal LLP", 6500)]
    assert "NO_BUYER" in r["checks"]["held"][1]["codes"] and "NO_TAX_CHARGED" in r["checks"]["held"][0]["codes"]
    assert r["checks"]["tie"] == {"state": "CHECKED", "collected_ledger": 130000, "collected_documents": 130000, "input_ledger": 1560, "input_documents": 1560, "other_ledger": 0}
    # the plan's example beside it: 8.8% of 11,300.00 less 1% of the first 11,300.00
    assert r["checks"]["compare"] == {"REGULAR": 128440, "QUICK": 99440 - 11300}
    name, folder, body, sheets = newest(w, "GST_RETURN", "to 2026-03-31")
    assert (name, folder) == ("GST-HST return to 2026-03-31 v1", "40-CPA-Worksheets/2026") and r["report"] == name
    assert "DRAFT - prepared for CPA review - not filed" in body["lines"] and body["notes"][0].startswith("DRAFT - prepared for CPA review - not filed.")
    assert ["109", "Net tax (105 - 108)", 128440] in sheets["Figures of the return"] and [x[1] for x in sheets["Credits"]] == ["Northwind Office Supply", "Lakeside Cafe"]
    assert all("read 2026-12-24" in t["rule"] for t in body["trace"] if "CRA" in t["rule"])
    # the same records give the same draft and no new version
    again = web(w, "gst_prepare", period_end="2026-03-31")
    assert (again["return_id"], again["report"]) == (r["return_id"], r["report"])
    assert period(web(w, "gst_list", fiscal_year=Y), "2026-03-31")["state"] == "PREPARED"


@pytest.mark.req("TAX-010")
@pytest.mark.req("TAX-024")
def test_a_filed_return_stays_and_later_documents_go_into_the_next_one(rw):
    w = rw
    i, bk = w["inst"], w["bk"]
    q1 = web(w, "gst_prepare", period_end="2026-03-31")
    at(i, datetime(2026, 4, 29, 15, tzinfo=UTC))
    seen = web(w, "gst_list", fiscal_year=Y)
    assert [(b["text"], b["kind"], b["amount_minor"]) for b in seen["bank_lines"]][0] == ("RECEIVER GENERAL GST34 NETFILE", "PAID", 128440)
    assert "RECEIVER GENERAL PAYROLL" not in str(seen["bank_lines"])
    line = seen["bank_lines"][0]["line_id"]
    done = [{"kind": "FILED", "period_end": "2026-03-31", "day": "2026-04-28"}, {"kind": "PAID", "period_end": "2026-03-31", "line_id": line}]
    # an AI host proposes, the user confirms
    assert i.call(bk.owner, "gst_record", company_id=bk.cid, entries=done)["outcome"] == "AWAITING_USER_CONFIRMATION"
    assert period(web(w, "gst_list", fiscal_year=Y), "2026-03-31")["state"] == "PREPARED"
    r = web(w, "gst_record", entries=done)
    assert [(e["kind"], e["amount_minor"]) for e in r["entries"]] == [("FILED", 128440), ("PAID", 128440)]
    p = period(web(w, "gst_list", fiscal_year=Y), "2026-03-31")
    assert (p["state"], p["filed"]["net"], p["open"]) == ("SETTLED", 128440, 0) and "changes" not in p
    assert refused(w, "gst_prepare", period_end="2026-03-31") == ("E-GST-FILED", "period_end")
    assert refused(w, "gst_record", entries=[done[1]]) == ("E-GST-LINE-USED", "line_id")
    assert refused(w, "gst_record", entries=[{"kind": "ADJUSTMENT", "period_end": "2026-03-31", "day": "2026-04-28", "amount": "5.00", "line": "104", "reason": "Too late"}])[0] == "E-GST-FILED"
    # a receipt and an invoice of the first quarter turn up later
    buy(w, "Harbour Hardware", "226.00", "2026-03-20", number="H-5", subtotal="200.00", tax="26.00")
    sell(w, "Dogwood Dental", "113.00", "2026-03-28", "3003", tax="13.00", subtotal="100.00")
    at(i, datetime(2026, 7, 10, 15, tzinfo=UTC))
    q2 = web(w, "gst_prepare")
    assert q2["to"] == "2026-06-30" and lines(q2, "101", "103", "106", "109", "114", "115") == (100000, 13000, 15600, -2600, 2600, 0)
    c = newest(w, "GST_RETURN", "to 2026-06-30")[3]["Credits"]
    assert [(x[1], x[6], x[8]) for x in c] == [("Harbour Hardware", 2600, "2026-03-31"), ("Maple Computers", 13000, "2026-06-30")]
    # the filed return is as it was; the difference is shown, and a new draft is only made on request
    r = web(w, "gst_list", fiscal_year=Y)
    p = period(r, "2026-03-31")
    assert p["filed"]["net"] == 128440 and p["lines"] == q1["lines"] and [(x["code"], x["number"], x["was"], x["now"]) for x in p["changes"]] == [("SALE_ADDED", "3003", 0, 1300)]
    assert ("GST_CHANGED_AFTER_FILING", "2026-03-31") in codes(r) and ("GST_DUE", "2026-06-30") in codes(r)
    a = web(w, "gst_prepare", period_end="2026-03-31", amend=True)
    assert a["amends_filed"] is True and lines(a, "101", "103", "106") == (1060000, 131300, 4160)
    assert period(web(w, "gst_list", fiscal_year=Y), "2026-03-31")["filed"]["net"] == 128440


@pytest.mark.req("TAX-024")
@pytest.mark.req("TAX-010")
def test_a_refund_is_followed_until_the_bank_shows_it_and_the_account_agrees_with_the_cra(rw):
    w = rw
    i = w["inst"]
    web(w, "gst_prepare", period_end="2026-06-30")
    web(w, "gst_record", entries=[{"kind": "FILED", "period_end": "2026-06-30", "day": "2026-07-10"}])
    p = period(web(w, "gst_list", fiscal_year=Y), "2026-06-30")
    assert (p["state"], p["open"]) == ("REFUND_OPEN", -2600)
    at(i, datetime(2026, 8, 20, 15, tzinfo=UTC))
    r = web(w, "gst_list", fiscal_year=Y)
    assert ("GST_REFUND_WAITING", "2026-06-30") in codes(r)
    b = next(x for x in r["bank_lines"] if x["kind"] == "REFUND")
    assert (b["amount_minor"], b["period_end"]) == (2600, "2026-06-30")
    web(w, "gst_record", entries=[{"kind": "REFUND", "period_end": "2026-06-30", "line_id": b["line_id"]}, {"kind": "BALANCE", "day": "2026-08-20", "amount": "0.00"}])
    r = web(w, "gst_list", fiscal_year=Y)
    assert period(r, "2026-06-30")["state"] == "SETTLED" and r["account"][-1]["balance"] == 0 and r["bank_lines"] == []
    assert not {"GST_REFUND_WAITING", "GST_BANK_LINES", "GST_BALANCE_DIFFERS"} & {c for c, _ in codes(r)}
    # no credit is claimed twice: the third quarter holds neither the laptop nor the late receipt, and its draft of the first is not a claim
    q3 = web(w, "gst_prepare", period_end="2026-09-30")
    assert (q3["credits"], lines(q3, "106", "109")) == (0, (0, 0)) and q3["to"] == "2026-09-30"
    # a corrected reading is the same bill: its credit was claimed with the second quarter and is not claimed again
    bk = w["bk"]
    sid, old, sha, cp = i.sql("SELECT d.source_id::text, d.record_id::text, d.source_sha256, b.copy_file_id FROM tfai_supplier_document d JOIN tfai_custody_binding b ON b.source_id = d.source_id "
                              "WHERE d.company_id = %s AND d.document_number = 'H-5'", [bk.cid])[0]
    v = doc("Harbour Hardware", "226.00", "2026-03-20", number="H-5", subtotal="200.00", tax="26.00") + [("supplier_gst_hst_number", GST), ("buyer", "CO-INV Synthetic")]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=sid, copy_file_id=cp, host="claude", model="synthetic-model-1", observed_sha256=sha, supersedes_record_id=old,
               classification={"kind": "RECEIPT", "evidence": ["supplier header", "document total"]}, values=[val(k, x, 10 + n) for n, (k, x) in enumerate(v)])
    assert i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                      decisions=[{"value_id": x["value_id"], "value_sha256": x["value_sha256"], "decision": "CONFIRM"} for x in rec["values"] if x["present"]])["ok"]
    q3 = web(w, "gst_prepare", period_end="2026-09-30")
    assert i.sql("SELECT count(*) FROM tfai_supplier_document WHERE company_id = %s AND document_number = 'H-5'", [bk.cid]) == [(2,)]
    assert (q3["credits"], lines(q3, "106", "109")) == (0, (0, 0)) and "changes" not in period(web(w, "gst_list", fiscal_year=Y), "2026-06-30")
    # the CRA assesses another figure, and its statement says so
    web(w, "gst_record", entries=[{"kind": "ASSESSED", "period_end": "2026-06-30", "day": "2026-08-20", "amount": "-16.00", "interest": "0.50"}])
    r = web(w, "gst_list", fiscal_year=Y)
    p = period(r, "2026-06-30")
    assert (p["state"], p["open"]) == ("TO_PAY", 1050) and r["account"][-1]["balance"] == 1050
    assert ("GST_ASSESSED_DIFFERS", "2026-06-30") in codes(r) and next(x for x in r["problems"] if x["code"] == "GST_BALANCE_DIFFERS")["amount"] == -1050
    ev = next(e for e in r["events"] if e["kind"] == "ASSESSED")
    web(w, "gst_record", entries=[{"kind": "VOID", "event_id": ev["event_id"], "reason": "Typed for the wrong period"}])
    assert period(web(w, "gst_list", fiscal_year=Y), "2026-06-30")["state"] == "SETTLED"
    web(w, "gst_prepare", period_end="2026-09-30")
    name, folder, _, sheets = newest(w, "GST_ACCOUNT")
    assert name.startswith("12 HST continuity 2026 v") and folder == "50-Corp-Reports/2026"
    assert [x[3] for x in sheets["Account with the CRA"]] == [128440, -128440, -2600, 2600] and sheets["Account with the CRA"][-1][4] == 0
    log = [t for (t,) in i.sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND text LIKE 'GST/HST%%' ORDER BY id", [w["bk"].cid])]
    assert "GST/HST: return filed, period to 2026-03-31." in log and any(t.startswith("GST/HST return 2026-01-01 to 2026-03-31: draft prepared.") for t in log)


def test_nothing_is_recorded_when_one_entry_of_the_list_is_wrong(rw):
    w = rw
    i, bk = w["inst"], w["bk"]
    n = i.sql("SELECT count(*) FROM tfai_gst_event WHERE company_id = %s", [bk.cid])[0][0]
    good = {"kind": "BALANCE", "day": "2026-08-01", "amount": "1.00"}
    for bad, want in [({"kind": "GIFT"}, ("E-INPUT", "kind")), ({"kind": "FILED", "period_end": "2026-05-31", "day": "2026-07-01"}, ("E-GST-PERIOD", "period_end")),
                      ({"kind": "PAID", "period_end": "2026-06-30", "day": "2027-01-01", "amount": "5.00"}, ("E-INPUT", "day")),
                      ({"kind": "PAID", "period_end": "2026-06-30", "day": "2026-08-01", "amount": "5,000"}, ("E-INPUT-AMOUNT", "amount")),
                      ({"kind": "PAID", "period_end": "2026-06-30", "day": "2026-08-01", "amount": "0"}, ("E-INPUT-AMOUNT", "amount")),
                      ({"kind": "PAID", "period_end": "2026-06-30", "line_id": str(uuid.uuid4())}, ("E-NOT-FOUND", "line_id")),
                      ({"kind": "ASSESSED", "period_end": "2026-09-30", "day": "2026-08-01", "amount": "5.00"}, ("E-GST-NOT-FILED", "period_end")),
                      ({"kind": "FILED", "period_end": "2026-12-31", "day": "2026-08-20"}, ("E-INPUT", "day")),
                      ({"kind": "VOID", "event_id": 999999, "reason": "None there"}, ("E-NOT-FOUND", "event_id")),
                      ({"kind": "ADJUSTMENT", "period_end": "2026-09-30", "day": "2026-08-01", "amount": "5.00", "line": "105", "reason": "Wrong line"}, ("E-INPUT", "line"))]:
        assert refused(w, "gst_record", entries=[good, bad]) == want, bad
    assert i.sql("SELECT count(*) FROM tfai_gst_event WHERE company_id = %s", [bk.cid])[0][0] == n
    assert refused(w, "gst_prepare", period_end="2026-08-31") == ("E-GST-PERIOD", "period_end")


# ------------------------------------------------------------------------------------------------------ the Quick Method
@pytest.fixture(scope="module")
def qw(tmp_path_factory, bootstrapped):
    w = registered(tmp_path_factory, "gstquick")
    gl(w, GL[:1])
    # Al and Bob's Lumber Yard, Hamilton (RC4058): sales with tax of $9,000 at 5% and $36,000 at 13% in the first quarter of the year
    sell(w, "Prairie Homes", "9000.00", "2026-02-10", "1", tax="428.57", subtotal="8571.43", place="AB")
    sell(w, "Harbour Homes", "36000.00", "2026-03-02", "2", tax="4141.59", subtotal="31858.41")
    sell(w, "Texas Homes", "700.00", "2026-03-05", "3", place="US")
    sell(w, "Harbour Homes", "11300.00", "2026-04-15", "4", tax="1300.00", subtotal="10000.00")
    buy(w, "Northwind Office Supply", "113.00", "2026-04-05", number="R-1001", subtotal="100.00", tax="13.00", lines=[("Paper and toner", "100.00")])
    buy(w, "Maple Computers", "1130.00", "2026-05-02", number="M-300", subtotal="1000.00", tax="130.00", lines=[("Laptop", "1000.00")])
    at(w["inst"], datetime(2026, 7, 5, 15, tzinfo=UTC))
    return w


QUICK = dict(effective_from="2026-01-01", method="QUICK", category="GOODS", not_excluded=True, reason="Letter of the CRA of December")


@pytest.mark.req("TAX-014")
def test_the_method_changes_only_on_a_confirmed_start_and_for_a_year(qw):
    w = qw
    i, bk = w["inst"], w["bk"]
    assert web(w, "gst_prepare", period_end="2026-03-31")["method"] == "REGULAR"  # applied for is not in force
    assert i.call(bk.owner, "gst_method_set", company_id=bk.cid, **QUICK)["outcome"] == "AWAITING_USER_CONFIRMATION"
    assert web(w, "gst_list", fiscal_year=Y)["methods"] == []
    for change, want in [({"effective_from": "2026-02-01"}, ("E-GST-START", "effective_from")), ({"not_excluded": False}, ("E-GST-EXCLUDED", "not_excluded")), ({"category": "FOOD"}, ("E-INPUT", "category")),
                         ({"method": "SIMPLE"}, ("E-INPUT", "method")), ({"associated_sales": "-1"}, ("E-INPUT-AMOUNT", "associated_sales")), ({"source_id": str(uuid.uuid4())}, ("E-NOT-FOUND", "source_id"))]:
        assert refused(w, "gst_method_set", **{**QUICK, **change}) == want
    m = web(w, "gst_method_set", **QUICK)
    assert (m["method"], m["effective_from"]) == ("QUICK", "2026-01-01")
    assert refused(w, "gst_method_set", effective_from="2026-07-01", method="REGULAR", reason="Back again") == ("E-GST-ONE-YEAR", "effective_from")
    r = web(w, "gst_list", fiscal_year=Y)
    assert ("GST_METHOD_NO_LETTER", None) in codes(r) and "GST_QUICK_LIMIT" not in str(codes(r))
    # the other category from the second quarter on is not another method
    assert web(w, "gst_method_set", **{**QUICK, "effective_from": "2026-04-01", "category": "SERVICES", "reason": "Consulting only"})["category"] == "SERVICES"


@pytest.mark.req("TAX-006")
@pytest.mark.req("TAX-008")
def test_the_quick_method_gives_the_worked_example_of_the_guide(qw):
    w = qw
    r = web(w, "gst_prepare", period_end="2026-03-31")
    # $36,000 at 4.4% = 1,584.00; credit 2.8% of $9,000 = 252.00; 1% of the first $30,000 = 300.00; net tax 1,032.00
    assert r["method"] == "QUICK" and lines(r, "101", "103", "106", "107", "109") == (4500000, 158400, 25200, 30000, 103200)
    assert r["rates"] == [{"charged": 5, "sales": 900000, "rate": 0, "remit": 0, "credit_rate": 2.8, "credit": 25200}, {"charged": 13, "sales": 3600000, "rate": 4.4, "remit": 158400}]
    assert ["13", 3600000, "4.4", 158400, None, 0] in newest(w, "GST_RETURN", "to 2026-03-31")[3]["Quick Method"]
    # services in the second quarter: 8.8% of $11,300, the first $30,000 of the year are used up; only the laptop, a capital asset, gives a credit
    run(w, "EXPENSE")
    d = {x["number"]: "DOC:" + x["id"] for x in full(w, "EXPENSE")["documents"]}
    assert lines(web(w, "gst_prepare", period_end="2026-06-30"), "103", "106", "107") == (99440, 0, 0)
    web(w, "invoice_answer", fiscal_year=Y, side="EXPENSE", answers=[{"subject": d["M-300"], "question": "KIND", "answer": "ASSET"}], reason="Checked")
    r = web(w, "gst_prepare", period_end="2026-06-30")
    assert lines(r, "101", "103", "106", "107", "109") == (1130000, 99440, 13000, 0, 86440) and r["checks"]["compare"]["REGULAR"] == 130000 - 14300
    assert [x[1] for x in newest(w, "GST_RETURN", "to 2026-06-30")[3]["Credits"]] == ["Maple Computers"]


def test_one_rate_for_all_when_ninety_percent_were_charged_at_it(qw):
    i = qw["inst"]
    rate = lambda v, t: i.sql("SELECT trim_scale(tfai_gst_rate_of(%s, %s, '2026-05-01'))::text", [v, t])[0][0]  # noqa: E731
    assert [rate(11300, 1300), rate(10500, 500), rate(11500, 1500), rate(11400, 1400), rate(9999, 0)] == ["13", "5", "15", "14", None]
    rows = {(c, str(p), str(s)): (str(r), str(k)) for c, p, s, r, k in i.sql("SELECT category, trim_scale(place_rate), trim_scale(supply_rate), trim_scale(rate), trim_scale(credit) FROM tfai_gst_quick_rates()")}
    assert len(rows) == 32 and [rows[("SERVICES", "13", s)][0] for s in ("5", "13", "14", "15")] == ["1.8", "8.8", "9.6", "10.4"]
    assert [rows[("GOODS", "13", s)] for s in ("5", "13", "14", "15")] == [("0", "2.8"), ("4.4", "0"), ("5.3", "0"), ("6.1", "0")]


@pytest.mark.req("TAX-014")
def test_the_limit_of_the_quick_method_is_the_guides_two_windows(tmp_path_factory, bootstrapped):
    """The five quarters of ABC Shoe Store (394,000 and 402,000: allowed) and the four of XYZ (416,000: not allowed), RC4058."""
    inst = world(tmp_path_factory, "gstlimit")
    bk = Books(inst, "SEC")
    w = {"inst": inst, "bk": bk}

    def sales(*quarters):  # (year, first month, dollars)
        with psycopg.connect(inst.super_url()) as c:
            c.execute("SET LOCAL session_replication_role = replica")
            c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) SELECT %s, 'FY2025-12-31', '2025-01-01', '2025-12-31', 'REGULAR', 'OPEN', 'REGULAR', 1, '2025' "
                      "WHERE NOT EXISTS (SELECT 1 FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2025-12-31')", [bk.cid, bk.cid])
            for y in (2025, 2026):
                docs = [{"id": f"{a}-{m}", "issue": f"{a}-{m:02d}-15", "value": v * 100, "tax_value": 0, "payment": "PAID"} for a, m, v in quarters if a == y]
                c.execute("INSERT INTO tfai_invoice_run (company_id, side, period_id, fiscal_year, result, result_sha256, run_by_id, run_at) SELECT company_id, 'INCOME', id, %s, %s, %s, 1, now() FROM tfai_fiscal_period "
                          "WHERE company_id = %s AND end_date = %s", [y, json.dumps({"documents": docs}), uuid.uuid4().hex * 2, bk.cid, f"{y}-12-31"])
        t = inst.sql("SELECT tfai_gst_quick_test(%s, '2026-04-01', 0)", [bk.cid])[0][0]
        return t["first_four"], t["last_four"], t["ok"], t["quarters_known"]

    assert sales((2025, 1, 78000), (2025, 4, 118000), (2025, 7, 128000), (2025, 10, 70000), (2026, 1, 86000)) == (39400000, 40200000, True, 5)
    assert sales((2025, 1, 92000), (2025, 4, 98000), (2025, 7, 103000), (2025, 10, 123000), (2026, 1, 123000))[2] is False
    assert w["bk"].cid


@pytest.mark.req("TAX-022")
def test_instalments_are_planned_for_annual_filers_above_the_threshold_only(qw):
    w = qw
    i = w["inst"]
    plan = lambda: i.sql("SELECT tfai_gst_instalments(%s, '2027-01-01', '2027-12-31')", [w["bk"].cid])[0][0]  # noqa: E731
    assert plan() == {"state": "NOT_APPLICABLE", "why": "NOT_ANNUAL"}
    settings(w, "ANNUAL", **{"F-040": False})
    r = web(w, "gst_list", fiscal_year=Y)
    assert [(p["from"], p["to"], p["due"]) for p in r["periods"]] == [("2026-01-01", "2026-12-31", "2027-03-31")]
    assert r["next_instalments"]["state"] == "NOT_REQUIRED" and r["next_instalments"]["yearly"] < 300000
    sell(w, "Harbour Homes", "33900.00", "2026-06-15", "5", tax="3900.00", subtotal="30000.00")
    run(w, "INCOME")
    p = web(w, "gst_list", fiscal_year=Y)["next_instalments"]
    assert p["state"] == "REQUIRED" and [(d["quarter_end"], d["due"]) for d in p["dates"]] == [("2027-03-31", "2027-04-30"), ("2027-06-30", "2027-07-31"), ("2027-09-30", "2027-10-31"), ("2027-12-31", "2028-01-31")]
    assert sum(d["amount"] for d in p["dates"]) == p["yearly"] == p["net_tax"] >= 300000


def test_a_filed_return_of_a_locked_year_cannot_be_taken_back(tmp_path_factory, bootstrapped):
    w = two_quarters(tmp_path_factory, "gstlock")
    inst, bk = w["inst"], w["bk"]
    at(inst, datetime(2026, 4, 29, 15, tzinfo=UTC))
    web(w, "gst_prepare", period_end="2026-03-31")
    filed = web(w, "gst_record", entries=[{"kind": "FILED", "period_end": "2026-03-31", "day": "2026-04-28"}])["entries"][0]["event_id"]
    paid = web(w, "gst_record", entries=[{"kind": "PAID", "period_end": "2026-03-31", "day": "2026-04-28", "amount": "10.00"}])["entries"][0]["event_id"]
    inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2026-01-01', '2026-12-31', 'LOCK', '{}', %s, now())", [bk.cid, bk.owner["id"]])
    assert refused(w, "gst_record", entries=[{"kind": "VOID", "event_id": filed, "reason": "Taken back after the lock"}])[0] == "E-YEAR-LOCKED"
    assert "filed" in period(web(w, "gst_list", fiscal_year=Y), "2026-03-31")
    web(w, "gst_record", entries=[{"kind": "VOID", "event_id": paid, "reason": "Entered twice"}])  # a payment may come, and be corrected, after the lock


@pytest.mark.req("TAX-006")
def test_a_company_that_is_not_registered_gets_no_return(tmp_path_factory, bootstrapped):
    w = registered(tmp_path_factory, "gstnone")
    settings(w, "QUARTERLY", **{"F-036": False, "F-037": None, "F-038": None, "F-039": None})
    assert web(w, "gst_list", fiscal_year=Y)["state"] == "NOT_REGISTERED"
    assert refused(w, "gst_prepare") == ("E-GST-NOT-REGISTERED", "F-036")


def test_the_migration_is_reversible_and_history_stops_it(rw, tmp_path_factory, bootstrapped):
    rw["inst"].forget_marks()
    with pytest.raises(AssertionError, match="E-GST-HISTORY"):
        rw["inst"].manage("migrate", "--database", "operator", "banking", "0039_office")
    inst = world(tmp_path_factory, "gstrev")
    now, functions = _head(inst), _functions(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0039_office")
    assert _head(inst) == 53
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now == 81 and _functions(inst) == functions
