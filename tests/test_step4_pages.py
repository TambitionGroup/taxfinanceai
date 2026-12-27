# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 4: the Node tests that need no database: the pages of the exchange rates, of the review of the invoices and of the import of the
year, of the bookkeeping, of the changes in the Inbox, and the reader of the text of a PDF (agent/k4/reader.js). The rules behind them have their tests in tests/test_exchange_rates.py,
tests/test_invoice_review.py, tests/test_year_import.py, tests/test_statement_batch.py and tests/test_inbox_change.py. Synthetic data only."""
import os

import pytest

from .test_worker import run_node

FILES = {"test/rates.test.mjs": 4, "test/invoice_review.test.mjs": 6, "test/year_import.test.mjs": 7, "test/k4_reader.test.mjs": 8, "test/bookkeeping.test.mjs": 9,
         "test/inbox_change.test.mjs": 5}


@pytest.mark.parametrize("name", FILES)
def test_the_pages_and_the_reader_of_step_4(name):
    out = run_node(dict(os.environ), name)
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {FILES[name]}" in out, out[-3000:]
