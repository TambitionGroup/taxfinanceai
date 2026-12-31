# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the Node tests that need no database: the reading of the owner's Outlook mailbox against an invented Microsoft
(worker/test/graph_fake.mjs), the page Match invoices, the pages for customers, suppliers, products, sales taxes and the look of the invoices, the pages for
quotes, invoices and recurring invoices, and those for payments, refunds, write-offs and the statement of account, with what their forms send. The rules behind them
have their tests in tests/test_outlook.py, tests/test_match_invoices.py, tests/test_trade_records.py, tests/test_sale_papers.py and tests/test_settle_papers.py.
Synthetic data only."""
import os

import pytest

from .test_worker import run_node

FILES = {"test/outlook.test.mjs": 7, "test/match.test.mjs": 13, "test/trade.test.mjs": 21, "test/sale.test.mjs": 24, "test/settle.test.mjs": 27}


@pytest.mark.parametrize("name", FILES)
def test_the_pages_of_step_7(name):
    out = run_node(dict(os.environ), name)
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {FILES[name]}" in out, out[-3000:]
