# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 5: the Node tests that need no database: the reconciliation on the page Ledger and comparison, and the CPA area.
The rules behind them have their tests in tests/test_reconcile_year.py, tests/test_papers.py and tests/test_t2_draft.py. Synthetic data only."""
import os

import pytest

from .test_worker import run_node

FILES = {"test/reconcile.test.mjs": 9, "test/cpa_papers.test.mjs": 11}


@pytest.mark.parametrize("name", FILES)
def test_the_pages_of_step_5(name):
    out = run_node(dict(os.environ), name)
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {FILES[name]}" in out, out[-3000:]
