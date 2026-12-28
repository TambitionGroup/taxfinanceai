# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 5 (TFAI-DEC-NEXT-004; TFAI-NVR-002 R-091; schema head 77): an invoice that is paid and booked in parts, and one with a credit
note, agree by their sums (acceptance criterion 11.10). A credit note is a document of its side with minus amounts. Synthetic data only."""
import psycopg.types.json
import pytest

from .step5_world import company
from .test_wp12_desk import _functions, _head
from .test_wp13_invoices import buy, by, full, problems, run, sell

BOOKS = [
    # an invoice booked payment by payment
    ("2026-03-10", "Granite Legal LLP first half", {"5300": "250.00", "2210": "32.50", "1010": "-282.50"}),
    ("2026-04-10", "Granite Legal LLP second half", {"5300": "250.00", "2210": "32.50", "1010": "-282.50"}),
    # an invoice and its credit note, one payment of what was left
    ("2026-03-05", "Northwind Office Supply N-10", {"5200": "100.00", "2210": "13.00", "2000": "-113.00"}),
    ("2026-03-20", "Northwind Office Supply credit N-11", {"5200": "-20.00", "2210": "-2.60", "2000": "22.60"}),
    ("2026-04-05", "Payment Northwind Office Supply", {"2000": "90.40", "1010": "-90.40"}),
    # an invoice and its credit note, booked as one amount
    ("2026-05-06", "Summit Courier", {"5200": "80.00", "2210": "10.40", "1010": "-90.40"}),
    # a purchase that was paid back in full
    ("2026-06-11", "Harbour Hardware", {"5200": "100.00", "2210": "13.00", "2100": "-113.00"}),
    ("2026-06-28", "Harbour Hardware refund", {"5200": "-100.00", "2210": "-13.00", "2100": "113.00"}),
    # an income invoice with a credit note
    ("2026-03-31", "Invoice 2001 Acme Industrial", {"1200": "1130.00", "4000": "-1000.00", "2210": "-130.00"}),
    ("2026-04-15", "Credit note 2002 Acme Industrial", {"1200": "-226.00", "4000": "200.00", "2210": "26.00"}),
    ("2026-04-30", "Payment Acme Industrial", {"1010": "904.00", "1200": "-904.00"})]
BANK = [("2026-03-10", "GRANITE LEGAL LLP", "-282.50"), ("2026-04-10", "GRANITE LEGAL LLP", "-282.50"), ("2026-04-05", "NORTHWIND OFFICE SUPPLY", "-90.40"), ("2026-05-06", "SUMMIT COURIER", "-90.40"),
        ("2026-04-30", "ACME INDUSTRIAL", "904.00")]
CARD = [("2026-06-11", "HARBOUR HARDWARE 12", "-113.00"), ("2026-06-28", "HARBOUR HARDWARE 12 REFUND", "113.00")]


@pytest.fixture(scope="module")
def nw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "credit", BOOKS, BANK, CARD)
    buy(w, "Granite Legal LLP", "565.00", "2026-03-08", kind="BILL", number="G-1", subtotal="500.00", tax="65.00", terms="Net 30", lines=[("Advice on two contracts", "500.00")])
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", kind="BILL", number="N-10", subtotal="100.00", tax="13.00")
    buy(w, "Northwind Office Supply", "-22.60", "2026-03-20", kind="BILL", number="N-11", subtotal="-20.00", tax="-2.60", lines=[("Returned toner", "-20.00")])
    buy(w, "Summit Courier", "113.00", "2026-05-01", kind="BILL", number="S-1", subtotal="100.00", tax="13.00")
    buy(w, "Summit Courier", "-22.60", "2026-05-04", kind="BILL", number="S-2", subtotal="-20.00", tax="-2.60")
    buy(w, "Harbour Hardware", "113.00", "2026-06-11", number="H-5", subtotal="100.00", tax="13.00")
    buy(w, "Harbour Hardware", "-113.00", "2026-06-25", number="H-6", subtotal="-100.00", tax="-13.00")
    buy(w, "Upper Signs", "-56.50", "2026-06-10", kind="BILL", number="U-9", subtotal="-50.00", tax="-6.50")
    sell(w, "Acme Industrial", "1130.00", "2026-03-31", "2001", tax="130.00", subtotal="1000.00")
    sell(w, "Acme Industrial", "-226.00", "2026-04-15", "2002", tax="-26.00", subtotal="-200.00")
    return w


@pytest.mark.req("AP-010")
@pytest.mark.req("AP-005")
def test_an_invoice_paid_in_parts_and_one_with_a_credit_note_agree_by_their_sums(nw):  # 11.10
    w = nw
    r = run(w, "EXPENSE")  # run() compares the classes of the postings with the ledger as well
    d = {k[1]: (x["value"], x["itc"], x["ledger"], x["how"], x["payment"], x["pay_how"]) for k, x in by(w, "EXPENSE").items()}
    assert d == {
        "G-1": (56500, 6500, "MATCHED", "PARTS", "PAID", "PARTS"),
        "N-10": (11300, 1300, "MATCHED", "NUMBER", "PAID", "TOGETHER"), "N-11": (-2260, -260, "MATCHED", "NUMBER", "PAID", "TOGETHER"),
        "S-1": (11300, 1300, "MATCHED", "TOGETHER", "PAID", "TOGETHER"), "S-2": (-2260, -260, "MATCHED", "TOGETHER", "PAID", "TOGETHER"),
        "H-5": (11300, 1300, "MATCHED", "NAME", "PAID", "NAME"), "H-6": (-11300, -1300, "MATCHED", "NAME", "PAID", "NAME"),
        "U-9": (-5650, -650, "MISSING", None, "CREDIT", None)}
    assert problems(r) == [("LEDGER_MISSING", "Upper Signs", "U-9")], r["problems"]
    assert r["tie"] == {"ledger": 66000, "classes": {"MATCHED": 66000}}
    both = next(x for x in full(w, "EXPENSE")["postings"] if x.get("parts"))
    assert (both["parts"], both["gross"], both["net"], both["tax"], both["days"]) == (2, 56500, 50000, 6500, ["2026-03-10", "2026-04-10"])
    # nothing changed: the same run again
    assert run(w, "EXPENSE")["run_id"] == r["run_id"]


@pytest.mark.req("AR-008")
def test_a_credit_note_to_a_customer_takes_back_the_income_and_its_tax(nw):
    w = nw
    r = run(w, "INCOME")
    assert {k[1]: (x["value"], x["tax_value"], x["ledger"], x["payment"]) for k, x in by(w, "INCOME").items()} == {
        "2001": (113000, 13000, "MATCHED", "PAID"), "2002": (-22600, -2600, "MATCHED", "PAID")}
    assert problems(r) == [] and r["tie"] == {"ledger": 80000, "classes": {"MATCHED": 80000}}
    run(w, "EXPENSE")
    quarter = lambda a, b: w["inst"].sql("SELECT tfai_gst_compute(%s, %s, %s, 'REGULAR') -> 'lines'", [w["bk"].cid, a, b])[0][0]  # noqa: E731
    # the invoice stands in the first quarter, its credit note in the second; credits 65.00 + 13.00 - 2.60, then 13.00 - 2.60 + 13.00 - 13.00 - 6.50
    for days, want in ((("2026-01-01", "2026-03-31"), (100000, 13000, 7540, 5460)), (("2026-04-01", "2026-06-30"), (-20000, -2600, 390, -2990))):
        lines = quarter(*days)
        assert (lines["101"], lines["103"], lines["106"], lines["109"]) == want, days


@pytest.mark.req("AP-010")
def test_a_part_that_stands_in_another_year_is_not_put_together(nw):
    """The classes of the postings always add up to the ledger of the year, so a posting outside of it stays by itself."""
    unit = lambda key, day, gross: {"key": key, "date": day, "descr": "Granite Legal LLP", "net": gross, "tax": 0, "gross": gross, "needs": True, "asset": False, "rows": []}  # noqa: E731
    d = {"id": "11111111-1111-4111-8111-111111111111", "party": "Granite Legal LLP", "nkey": "", "issue": "2026-12-20", "due": None, "gross": [10000], "net": [10000], "total": 10000, "waits": False, "dup": False, "no_entry": False, "share": 100}
    join = lambda units, ans=(): nw["inst"].sql("SELECT tfai_invoice_join_parts(%s, %s, %s, '{}', '2026-01-01', '2026-12-31')", [psycopg.types.json.Jsonb(x) for x in ([d], units, list(ans))])[0][0]  # noqa: E731
    assert join([unit("a", "2026-12-21", 4000), unit("b", "2027-01-05", 6000)])["match"] == {}
    got = join([unit("a", "2026-12-21", 4000), unit("b", "2026-12-28", 6000), unit("c", "2027-01-05", 6000)])
    assert got["match"][d["id"]]["how"] == "PARTS" and [(x["gross"], x.get("parts")) for x in got["units"]] == [(6000, None), (10000, 2)]
    # what a person said needs no invoice, or refused, is no part
    for said in ({"subject": "POSTING:b", "question": "NO_INVOICE", "target": "", "answer": "YES"}, {"subject": f"DOC:{d['id']}", "question": "LEDGER", "target": "b", "answer": "REJECT"}):
        assert join([unit("a", "2026-12-21", 4000), unit("b", "2026-12-28", 6000)], [said])["match"] == {}


@pytest.mark.req("AP-010")
def test_an_amount_with_the_other_sign_is_no_part_of_a_credit_note(nw):
    w, i, bk = nw, nw["inst"], nw["bk"]
    src, rid = buy(w, "Quillworks", "-113.00", "2026-06-15", number="Q-1", subtotal="100.00", tax="-13.00", confirm=False)
    i.ok(bk.owner, "invoice_review", company_id=bk.cid, record_id=rid, result="OK")
    r = i.web_call(bk.owner, "invoice_mark", company_id=bk.cid, source_id=src, mark="ACCEPTED", reason="Typed from the paper")
    assert r["ok"] is False and r["code"] == "E-INVOICE-CHECK" and r["items"][0]["code"] in ("INCOMPLETE", "BAD_ARITHMETIC"), r


@pytest.mark.req("AP-012")
def test_the_way_back_is_refused_while_a_credit_note_is_registered(tmp_path_factory, bootstrapped, nw):
    i = nw["inst"]
    here = (_functions(i), _head(i))
    res = i.manage("migrate", "--database", "operator", "banking", "0061_cost_invoice", check=False)
    assert res.returncode != 0 and "E-CREDIT-NOTE-HISTORY" in res.stdout + res.stderr
    i.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(i), _head(i)) == here
    j = company(tmp_path_factory, "creditback")["inst"]
    there = (_functions(j), _head(j))
    j.manage("migrate", "--database", "operator", "banking", "0061_cost_invoice")
    assert _head(j) == 75
    rule = "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'tfai_customer_invoice_total_minor_check'"
    assert "total_minor >= 1" in j.sql(rule)[0][0]
    j.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(j), _head(j)) == there
    assert "total_minor <> 0" in j.sql(rule)[0][0]
