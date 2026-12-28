# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Probe of the independent review of step 5, round 2 (head 22e3d7d): the corrections of findings F1 and F2. Synthetic data only.
Not part of the builder's branch."""
from .step5_world import Y, company
from .test_cost_items import cw  # noqa: F401
from .test_papers import CODES, c
from .test_reconcile_year import both_sides, shown
from .test_wp03_dependency import val
from .test_wp05_supplier import doc
from .test_wp06_cpa import pdf_reading, record
from .test_wp13_invoices import buy, full, run, web

LOAN = ("2026-02-10", "Loan from the owner", {"1010": "500.00", "3500": "-500.00"})
IN = ("2026-02-10", "LOAN FROM OWNER", "500.00")


def aje(w, amount="1000.00"):
    v = [("aje_1.date", "2026-12-31"), ("aje_1.description", "Consulting fee paid by the owner"), ("aje_1.line.1.account_code", "5300"), ("aje_1.line.1.debit", amount),
         ("aje_1.line.2.account_code", "1010"), ("aje_1.line.2.credit", amount)]
    _, rec = pdf_reading(w["bk"], v, kind="OTHER", label="cpa-r2")
    assert record(w, rec, locator="aje_1", kind="BOOK")["ok"]


def state(w):
    n = web(w, "reconcile_year", fiscal_year=Y)["open_differences"]
    got = {(x["source"], x["code"]): x for x in shown(w)["items"]}
    return n, got, [g["code"] for g in web(w, "paper_list", fiscal_year=Y)["gate"]]


def test_a_balance_moved_by_an_entry_holds_the_papers_until_a_person_explains(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "rtwoa", [LOAN], [IN], None, codes=CODES, tax={"F-039": "ANNUAL", "F-040": False}, balance=True)
    both_sides(w)
    assert state(w)[0] == 0
    aje(w)
    n, got, gate = state(w)
    x = got[("BALANCE", "BALANCE")]
    assert (n, x["group"], x["state"], x["amount"], x["ledger"], x["difference"], x["adjusted"], gate) == (1, "DIFFERS", "OPEN", c("10500.00"), c("9500.00"), c("-1000.00"), c("-1000.00"), []), (x, gate)  # an open difference does not hold a paper back
    waits = lambda: [m["reason"] for m in web(w, "year_review", fiscal_year=Y)["missing"] if m["code"] == "NOT_RECONCILED"]  # noqa: E731
    assert waits() == ["DIFFERENCES"], waits()  # it holds "Reviewed"
    assert web(w, "difference_explain", fiscal_year=Y, keys=[x["key"]], reason_code="OTHER", reason="Checked with the statement")["open_differences"] == 0
    assert waits() == [], waits()


def test_explaining_a_missing_line_does_not_explain_an_unrelated_entry(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "rtwob", [LOAN], [IN, ("2026-12-30", "MONTHLY FEE", "-30.00")], None, balance=True)
    both_sides(w)
    aje(w)
    n, got, _ = state(w)
    assert n == 2 and got[("BALANCE", "BALANCE")]["difference"] == c("-970.00"), got
    web(w, "difference_explain", fiscal_year=Y, keys=[got[("BANK", "NOT_IN_LEDGER")]["key"]], reason_code="OTHER", reason="Fee of the bank")
    n, got, _ = state(w)
    assert (n, got[("BALANCE", "BALANCE")]["state"]) == (1, "OPEN"), got


def test_observed_a_reason_on_an_invoice_also_settles_its_bank_line_and_the_balance(tmp_path_factory, bootstrapped):  # limit 5 of the build note
    w = company(tmp_path_factory, "rtwoc", [LOAN], [IN, ("2026-05-06", "BIRCH HOSTING", "-226.00")], None, balance=True)
    buy(w, "Birch Hosting", "226.00", "2026-05-05", number="B-9", subtotal="200.00", tax="26.00")
    both_sides(w)
    n, got, _ = state(w)
    inv = got[("INVOICES", "NOT_IN_LEDGER")]
    assert (n, [p["text"] for p in inv["parts"]], got[("BALANCE", "BALANCE_ITEMS")]["state"]) == (2, ["BIRCH HOSTING"], "OPEN"), got
    web(w, "difference_explain", fiscal_year=Y, keys=[inv["key"]], reason_code="OTHER", reason="To be booked")
    n, got, _ = state(w)
    bal = got[("BALANCE", "BALANCE_ITEMS")]
    assert (n, bal["state"], bal["difference"]) == (0, "EXPLAINED", c("226.00")), bal


def bill(cw, n):
    w, i, bk = cw, cw["inst"], cw["bk"]
    src = i.register(bk.usr, bk.cid, f"%PDF-1.4 a synthetic yearly bill of round two {n}".encode(), f"yearly r2 {n}.pdf", "application/pdf")
    item = web(w, "cost_item_enter", source_id=src, use="HOME_INSURANCE", party="Quarry Mutual", from_date="2026-05-01", to_date="2026-05-31", date=f"2026-05-{10 + n}", total="240.00", tax="0", payer="OWNER", paid_by="Sam Example")["item"]
    web(w, "cost_item_review", item_id=item["item_id"], version_no=1, decision="ACCEPT", reason="Another month of the same policy")
    copy, sha = i.sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=src, copy_file_id=copy, host="claude", model="synthetic-model-1", observed_sha256=sha, classification={"kind": "BILL", "evidence": ["supplier header"]},
               values=[val(k, v, 10 + m) for m, (k, v) in enumerate(doc("Quarry Mutual", "240.00", f"2026-05-{10 + n}", f"QR-{n}", buyer="CO-INV Synthetic"))])
    i.ok(bk.owner, "invoice_review", company_id=bk.cid, record_id=rec["record_id"], result="OK", private_cost=True)
    return src


def found(cw, n):
    d = next(d for d in full(cw, "EXPENSE")["documents"] if d["number"] == f"QR-{n}")
    return d["value"], float(d["share"])


def refusal(cw, **p):
    r = cw["inst"].web_call(cw["bk"].owner, "invoice_mark", company_id=cw["bk"].cid, mark="ACCEPTED", **p)
    assert r["ok"] is False, r
    return r["code"], [x["code"] for x in r["items"]]


def test_private_against_a_reviewed_part_needs_a_reason_and_no_choice_keeps_the_part(cw):  # noqa: F811
    src = bill(cw, 1)
    assert refusal(cw, source_id=src, cost="PERSONAL") == ("E-INVOICE-REASON", ["COST_DIFFERS"])
    web(cw, "invoice_mark", source_id=src, mark="ACCEPTED")  # no choice of cost at all
    assert found(cw, 1) == (24000, 27.5)


def test_private_answered_before_the_press_also_needs_a_reason(cw):  # noqa: F811
    src = bill(cw, 2)
    run(cw, "EXPENSE")
    seen = web(cw, "invoice_documents", fiscal_year=Y, view="REVIEW", source_id=src)["review"]["invoice"]
    web(cw, "invoice_answer", fiscal_year=Y, side="EXPENSE", reason="Looked at it", answers=[{"subject": "DOC:" + seen["document_id"], "question": "COST", "answer": "PERSONAL", "reason": "Looked at it"}])
    assert refusal(cw, source_id=src, cost="PERSONAL") == ("E-INVOICE-REASON", ["COST_DIFFERS"])
    web(cw, "invoice_mark", source_id=src, mark="ACCEPTED", cost="PERSONAL", reason="It insures the cottage")
    assert found(cw, 2) == (24000, 0.0)
