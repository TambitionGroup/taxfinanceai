"""WP-06 increment G: the AT-077 input fixture (FSD 1.0 FU-34; LED-010 in R1b, WP-06; TFAI-DEC-R1B-001).

AT-077 (shareholder loan repayment deadlines and warnings) is an R2 scenario. Its input in R1b is the ledger's general
ledger export of the shareholder loan account, read by ledger_report_import as GL_DETAIL. This fixture is that export
for one synthetic fiscal year: a credit-normal account "2400 Due to shareholder" with a starting balance of 12,000.00,
two advances, two repayments and one personal expense paid by the company, ending at 8,500.00. The test checks the
import against the hand-computed running balances (12,000.00 + 5,000.00 − 3,000.00 − 2,500.00 + 1,000.00 − 4,000.00 =
8,500.00), the coverage and the ledger basis. Nothing of R2 (deadlines, warnings, series flag) is built here.
Synthetic data only."""
import pytest

from .conftest import super_sql
from .test_wp01_settings import users  # noqa: F401
from .test_wp06_reports import GL_COLS, company, imp, source

AT077_GL = ("Synthetic Holdings Ltd\nAccount Transactions (General Ledger)\nDate Range: 2025-01-01 to 2025-12-31\n"
            "Report Type: Accrual\n\n"
            "Account Number,Account Name,Date,Description,Debit,Credit,Balance\n"
            "2400,Due to shareholder,,Starting Balance,,,12000.00\n"
            "2400,Due to shareholder,2025-02-15,Shareholder advance,,5000.00,17000.00\n"
            "2400,Due to shareholder,2025-04-30,Repayment to shareholder,3000.00,,14000.00\n"
            "2400,Due to shareholder,2025-07-31,Personal expense paid by the company,2500.00,,11500.00\n"
            "2400,Due to shareholder,2025-10-15,Shareholder advance,,1000.00,12500.00\n"
            "2400,Due to shareholder,2025-12-31,Repayment to shareholder,4000.00,,8500.00\n"
            "2400,Due to shareholder,,Totals and Ending Balance,9500.00,6000.00,8500.00\n")

# (date, debit, credit, running balance) in cents, computed by hand from the rows above
EXPECTED = [("2025-02-15", 0, 500_000, 1_700_000), ("2025-04-30", 300_000, 0, 1_400_000),
            ("2025-07-31", 250_000, 0, 1_150_000), ("2025-10-15", 0, 100_000, 1_250_000),
            ("2025-12-31", 400_000, 0, 850_000)]


@pytest.mark.req("LED-010")
def test_at077_the_shareholder_loan_gl_export_is_read_with_its_hand_computed_balances(users):
    cid = company(users)
    gl = imp(users, cid, source(users, cid, AT077_GL, "at077-gl"), "GL_DETAIL", GL_COLS)
    assert gl["ok"] is True, gl
    assert (gl["kind"], gl["as_of"], gl["coverage"], gl["row_count"]) == (
        "GL_DETAIL", "2025-12-31", {"from": "2025-01-01", "to": "2025-12-31"}, 5), gl
    rows = super_sql("SELECT entry_date::text, debit_minor, credit_minor, balance_minor FROM tfai_ledger_detail_line "
                     "WHERE report_id = %s AND account_code = '2400' ORDER BY line_no", [gl["report_id"]])
    assert rows == EXPECTED
    assert sum(r[1] for r in rows) == 950_000 and sum(r[2] for r in rows) == 600_000
    assert 1_200_000 + sum(r[2] - r[1] for r in rows) == rows[-1][3] == 850_000  # credit-normal: credits add
    b = gl["ledger_basis"]  # LED-006: the figures carry their export's as-of, age and coverage
    assert (b["source"], b["report_id"], b["as_of"]) == ("LEDGER_REPORT", gl["report_id"], "2025-12-31")
    assert b["coverage"] == {"from": "2025-01-01", "to": "2025-12-31", "basis": "EXPORT_HEADER"}, b
