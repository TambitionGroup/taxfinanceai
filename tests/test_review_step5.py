# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Probe of the independent review of step 5 (head 3d9abcc). It records what the program does today: a pass confirms the behaviour described.
Synthetic data only. Not part of the builder's branch."""
import pytest

from .step5_world import Y, company
from .test_papers import CODES, c, made, marked
from .test_wp06_cpa import pdf_reading, record
from .test_wp13_invoices import buy, run, web

ROWS = [("2026-03-05", "Northwind Office Supply N-10", {"5200": "100.00", "2210": "13.00", "1010": "-113.00"})]
BANK = [("2026-03-05", "NORTHWIND OFFICE SUPPLY", "-113.00")]
# an entry of the CPA that credits the bank although ledger and statement already agree
ENTRY = [("aje_1.date", "2026-12-31"), ("aje_1.description", "Consulting fee paid by the owner"), ("aje_1.line.1.account_code", "5300"), ("aje_1.line.1.debit", "1000.00"),
         ("aje_1.line.2.account_code", "1010"), ("aje_1.line.2.credit", "1000.00")]


@pytest.fixture(scope="module")
def vw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "review", ROWS, BANK, None, codes=CODES, tax={"F-039": "ANNUAL", "F-040": False}, balance=True)
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="N-10", subtotal="100.00", tax="13.00")
    run(w, "EXPENSE")
    return w


def balance_item(w, **kw):
    r = web(w, "reconcile_list", fiscal_year=Y, **kw)
    x = [i for i in r["items"] if i["source"] == "BALANCE"]
    assert len(x) == 1, r["items"]
    return r, x[0]


def test_observed_balance_is_explained_when_the_ledger_equals_the_bank_and_an_entry_moves_the_bank(vw):
    w = vw
    assert web(w, "reconcile_year", fiscal_year=Y)["open_differences"] == 0
    r, x = balance_item(w, group="AGREES", source="BALANCE")
    assert (x["group"], x["amount"], x["ledger"]) == ("AGREES", c("9887.00"), c("9887.00")), x
    w["src"], w["rec"] = pdf_reading(w["bk"], ENTRY, kind="OTHER", label="cpa-entry")
    assert record(w, locator="aje_1", kind="BOOK")["ok"]
    again = web(w, "reconcile_year", fiscal_year=Y)
    r, x = balance_item(w)
    # the books after the entry hold 8,887.00 while the statement holds 9,887.00, and nothing is open
    assert (again["open_differences"], r["left"], x["state"], x["code"], x["amount"], x["ledger"], x["difference"]) == (0, 0, "EXPLAINED", "ADJUSTING_ENTRY", c("9887.00"), c("9887.00"), 0), x
    assert [g["code"] for g in web(w, "paper_list", fiscal_year=Y)["gate"]] == []
    made(w, "FINANCIAL_STATEMENTS")
    cash = [row for _, row in marked(w, "FINANCIAL_STATEMENTS", "Balance sheet") if row[0] == "Cash"]
    assert [row[1] for row in cash] == [c("8887.00")], cash
