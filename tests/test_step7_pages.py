# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the Node tests that need no database: the reading of the owner's Outlook mailbox against an invented Microsoft
(worker/test/graph_fake.mjs), the page Match invoices, the pages for customers, suppliers, products, sales taxes and the look of the invoices, the pages for
quotes, invoices and recurring invoices, those for payments, refunds, write-offs and the statement of account, those for bills and what is to be paid, the
page with all transactions, the accounts with their reconciliation and the files of the bank, the year-end entries with what payroll, GST/HST and the CPA enter in own books, the change to own books, the 15 reports with their PDF and CSV,
the internal reports with their charts and comments, and the dividends, each with what its forms send. The rules behind them have their tests in tests/test_outlook.py, tests/test_match_invoices.py, tests/test_trade_records.py, tests/test_sale_papers.py,
tests/test_settle_papers.py, tests/test_bill_papers.py, tests/test_transactions.py, tests/test_book_accounts.py, tests/test_bank_files.py, tests/test_securities.py,
tests/test_owed_entries.py, tests/test_year_end.py, tests/test_change_over.py, tests/test_book_reports.py, tests/test_pay_reports.py, tests/test_internal_reports.py and tests/test_dividends.py. Synthetic data only."""
import os

import pytest

from .test_worker import run_node

FILES = {"test/outlook.test.mjs": 7, "test/match.test.mjs": 13, "test/trade.test.mjs": 21, "test/sale.test.mjs": 24, "test/settle.test.mjs": 35, "test/bill.test.mjs": 26,
         "test/entry.test.mjs": 29, "test/accounts.test.mjs": 22, "test/yearend.test.mjs": 15, "test/change.test.mjs": 16, "test/report.test.mjs": 34, "test/pack.test.mjs": 23, "test/dividend.test.mjs": 27}


@pytest.mark.parametrize("name", FILES)
def test_the_pages_of_step_7(name):
    out = run_node(dict(os.environ), name)
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {FILES[name]}" in out, out[-3000:]
