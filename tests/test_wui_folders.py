"""The folders of the Inbox (OD-079; FSD 1.0 Part B FU-2; schema head 46): the year and the kind read from folder names, what
K3 takes in a listing, and the reverse. The walk through the folders is tested with K4 (worker/test/k4_intake.test.mjs).
Synthetic data only."""
import pytest

from .b19_world import Inst

KINDS = {
    "banking": "BANKING", "Banking": "BANKING", "01-banking": "BANKING", "investment": "INVESTMENT", "Investments": "INVESTMENT",
    "invoice-income": "INVOICE_INCOME", "27-Invoices-Income": "INVOICE_INCOME", "invoice-expense": "INVOICE_EXPENSE",
    "Expenses Invoices": "INVOICE_EXPENSE", "Ledger-Report": "LEDGER_REPORT", "ledger_reports": "LEDGER_REPORT",
    "Timesheet-payroll": "TIMESHEET_PAYROLL", "Corporation": "CORPORATION", "CPA-report": "CPA_REPORT", "CRA-report": "CRA_REPORT",
    "24-CPA-Worksheets": "CPA_REPORT", "29-CRA-Notices": "CRA_REPORT", "25-Corporation-Documents": "CORPORATION",
    "25-Tax-Form": "TAX_SLIP", "Tax Slips": "TAX_SLIP",
    "CRA": "CRA_REPORT", "bank": None, "invoices": None, "bankings misc": None, "": None, "2026": None,
}


@pytest.fixture(scope="module")
def fo(tmp_path_factory, bootstrapped):
    yield Inst("fold", tmp_path_factory.mktemp("folders")).install()


@pytest.mark.req("SRC-007")
def test_a_folder_name_gives_a_year_and_a_kind_only_when_it_is_one_of_the_names(fo):
    got = {n: fo.sql("SELECT tfai_folder_hint(%s)", (n,))[0][0]["kind"] for n in KINDS}
    assert got == KINDS
    hint = lambda p: tuple(fo.sql("SELECT tfai_folder_hint(%s)", (p,))[0][0][k] for k in ("year", "kind"))  # noqa: E731
    assert hint("2026/27-Invoices-Income") == (2026, "INVOICE_INCOME")
    assert hint("2025/banking/2024 old") == (2025, "BANKING")   # a year is a folder of its own
    assert hint("banking/CRA-report") == (None, "CRA_REPORT")   # the deepest name counts
    assert hint("20266/banking") == (None, "BANKING")
    clean = lambda p: fo.sql("SELECT tfai_intake_folder(%s)", (p,))[0][0]  # noqa: E731
    assert clean("/2026//ban<k>ing/") == "2026/banking" and clean(None) == "" and len(clean("x" * 200 + "/" + "y" * 200)) == 255


@pytest.mark.req("SRC-007")
def test_no_folder_is_left_alone_any_more_and_the_reverse_restores_the_rule(fo):
    """WP-14 (Owner, 2026-12-24): folder 26 is read. The rule of head 49 comes back with the reverse."""
    names = ("26-Timesheet-Payroll", "2026/payroll", "Pay Roll", "PAYSTUBS/2025", "pay-slips", "x/Timesheets/y")
    private = lambda: [fo.sql("SELECT tfai_folder_private(%s)", (p,))[0][0] for p in (*names, "2026/21-Banking", "payments")]  # noqa: E731
    assert not any(private())
    fo.manage("migrate", "--database", "operator", "banking", "0036_drive_output")
    assert _head(fo) == 50 and private() == [True] * len(names) + [False, False]
    fo.manage("migrate", "--database", "operator", "--noinput")
    assert not any(private())


def _functions(inst):
    return inst.sql("SELECT p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                    "WHERE n.nspname = 'public' AND p.prokind = 'f' ORDER BY 1")


def _head(inst):
    return inst.sql("SELECT column_default::int FROM information_schema.columns WHERE table_name = 'tfai_instance' AND column_name = 'schema_head'")[0][0]


@pytest.mark.req("SRC-007")
def test_the_release_goes_back_and_forward_with_the_functions_unchanged(fo):
    col = "SELECT count(*) FROM information_schema.columns WHERE table_name = 'tfai_intake_item' AND column_name = 'folder'"
    here = _functions(fo)
    text = "SELECT description FROM tfai_tool WHERE name = 'settings_submit'"  # UL-045: one sentence more, taken off again
    said, more = fo.sql(text)[0][0], " A new account needs an account_id made by the caller: a new random UUID in lower-case letters."
    fo.manage("migrate", "--database", "operator", "banking", "0031_wui_overview")
    assert said.endswith(more) and fo.sql(text) == [(said.removesuffix(more),)]
    assert _head(fo) == 45 and fo.sql(col) == [(0,)]
    assert not [r for r in _functions(fo) if r[0].startswith(("tfai_intake_folder", "tfai_folder_hint", "tfai_source_folder"))]
    fo.manage("migrate", "--database", "operator", "--noinput")
    assert _head(fo) == 62 and _functions(fo) == here and fo.sql(text) == [(said,)]
