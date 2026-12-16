"""B-14 Ontario CCPC/HST checklist (FSD 0.3 FC-07.06; T07-01…T07-06). Computed on request, read-only.
Synthetic facts and invoices only; no tax figure is ever produced."""
import json
import re

import pytest

from .conftest import super_sql
from .fixtures import make_user
from .mcp import ok, settle
from .test_b03_membership import create_self, grant

FACTS = {"ccpc_status": "CCPC", "hst_registered": True, "itc_records": "INVOICES_RETAINED"}
FORBIDDEN_KEYS = re.compile(r'"(tax_due|tax_payable|amount_owing|itc_eligible|itc_eligibility|eligible_itc|deadline|due_date|'
                            r'filing_deadline|payment_due|refund)"', re.I)


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b14")
    u = {k: make_user(k, tmp) for k in ("OWNER-A",)}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Checklist Synthetic")
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2025-01-01",
       functional_currency="CAD")
    short = create_self(u["OWNER-A"], "CO-S Short Period Synthetic")
    settle(u["OWNER-A"], "profile_set", company_id=short, fiscal_year_end="12-31", fiscal_period_start="2026-06-01",
       functional_currency="CAD")
    return {"u": u, "A": a, "S": short}


def checklist(fx, cid="A", **kw):
    return ok(fx["u"]["OWNER-A"], "checklist_ontario", company_id=fx[cid], **kw)


@pytest.mark.tid("T07-01")
def test_every_item_has_an_official_url_and_retrieval_date_or_is_unverified_for_the_year(fx):
    for year in (2026, 2025):
        c = checklist(fx, tax_year=year, facts=FACTS, payees=[{"ref": "P-1", "non_resident": True}],
                      invoices=[{"ref": "I-1", "subtotal": "1.00", "tax": "0.13", "total": "1.13", "currency": "CAD",
                                 "imported_service": True}])
        assert c["label"] == "DRAFT" and {it["item_id"] for it in c["items"]} == {f"CK-{i:02d}" for i in range(1, 11)}
        for it in c["items"]:
            assert re.match(r"^https://www\.(canada|ontario)\.ca/", it["official_url"]), it
            assert it["retrieval_date"] == "2026-11-26" or it["status"] == "UNVERIFIED_FOR_YEAR"
            if year == 2025:  # findings survive as flags
                assert it["status"] == "UNVERIFIED_FOR_YEAR"
        if year == 2025:
            assert {f for it in c["items"] for f in it["flags"]} >= {"CPA_CONFIRMATION_REQUIRED"}
    shipped = super_sql("SELECT count(*), count(*) FILTER (WHERE official_url ~ '^https://www\\.(canada|ontario)\\.ca/') "
                        "FROM tfai_checklist_item")[0]
    assert shipped[0] == shipped[1]


@pytest.mark.tid("T07-02")
def test_missing_tax_year_ccpc_status_and_itc_facts_are_blocked_without_a_figure(fx):
    c = checklist(fx)
    assert c["status"] == "BLOCKED" and "tax_year" in c["missing_facts"]
    c = checklist(fx, tax_year=2026, facts={"hst_registered": True})
    blocked = {it["item_id"]: it for it in c["items"] if it["status"] == "BLOCKED"}
    missing = {f for it in blocked.values() for f in it["missing_facts"]}
    assert {"ccpc_status", "itc_records"} <= missing and c["status"] == "BLOCKED"
    assert not re.search(r"\d+\.\d+ ?%|\$\s?\d", json.dumps(c))  # no rate or final figure


@pytest.mark.tid("T07-03")
def test_a_seven_month_fiscal_period_is_flagged_short(fx):
    c = checklist(fx, cid="S", tax_year=2026, facts=FACTS)
    assert c["fiscal_period"] == {"start": "2026-06-01", "end": "2026-12-31", "months": 7}
    assert any("SHORT_PERIOD" in it["flags"] for it in c["items"])
    full = checklist(fx, tax_year=2026, facts=FACTS)
    assert not any("SHORT_PERIOD" in it["flags"] for it in full["items"])


@pytest.mark.tid("T07-04")
def test_non_resident_payee_and_imported_service_need_cpa_confirmation(fx):
    c = checklist(fx, tax_year=2026, facts=FACTS,
                  payees=[{"ref": "PAYEE-1", "non_resident": True}, {"ref": "PAYEE-2", "non_resident": False}],
                  invoices=[{"ref": "INV-9", "subtotal": "100.00", "tax": "0.00", "total": "100.00", "currency": "CAD",
                             "imported_service": True}])
    cpa = [it for it in c["items"] if it["status"] == "CPA_CONFIRMATION_REQUIRED"]
    assert {it["subject_ref"] for it in cpa} == {"PAYEE-1", "INV-9"}
    assert {it["item_id"] for it in cpa} == {"CK-09", "CK-08"}


@pytest.mark.tid("T07-05")
def test_invoice_arithmetic_only_and_no_tax_output_fields(fx):
    c = checklist(fx, tax_year=2026, facts=FACTS, invoices=[
        {"ref": "INV-OK", "subtotal": "100.00", "tax": "13.00", "total": "113.00", "currency": "CAD"},
        {"ref": "INV-BAD", "subtotal": "100.00", "tax": "13.00", "total": "112.00", "currency": "CAD"}])
    arith = {it["subject_ref"]: it["status"] for it in c["items"] if it["item_id"] == "CK-10"}
    assert arith == {"INV-OK": "OK", "INV-BAD": "ARITHMETIC_MISMATCH"}
    assert not FORBIDDEN_KEYS.search(json.dumps(c))
    spec = json.dumps([r[0] for r in super_sql("SELECT rule FROM tfai_checklist_item")])
    assert not FORBIDDEN_KEYS.search(spec)


@pytest.mark.tid("T07-06")
def test_an_unsupported_tax_year_is_blocked(fx):
    for year in (2024, 2027):
        c = checklist(fx, tax_year=year, facts=FACTS)
        assert c["status"] == "BLOCKED" and c["reason"] == "UNSUPPORTED_YEAR" and c["items"] == []
