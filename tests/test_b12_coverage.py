"""B-12 statement coverage check (FSD 0.3 FC-03.04) and CPA multi-company access. Synthetic data only."""
import uuid

import pytest

from .conftest import super_sql
from .fixtures import make_user
from .mcp import code, ok
from .test_b03_membership import accept, create_self, grant, invite
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_h1_sources import register


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b12")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "OWNER-B", "CPA-AB")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Coverage Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Coverage Synthetic")
    for owner, cid in ((u["OWNER-A"], a), (u["OWNER-B"], b)):
        assert accept(u["CPA-AB"], invite(owner, cid, u["CPA-AB"].email, "CPA")).status_code == 302
        # S03R-04: an import needs the company profile (its functional currency)
        ok(owner, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
           functional_currency="CAD")
    return {"u": u, "A": a, "B": b}


def account(fx, cid):
    who = fx["u"]["CPA-AB"]
    acct = ok(who, "account_register", company_id=cid, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name=f"Chq {uuid.uuid4().hex[:4]}", identifier="5555")["account_id"]
    mapping = ok(who, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return acct, mapping


def statement(fx, cid, acct, mapping, start, end):
    who = fx["u"]["CPA-AB"]
    src = register(who, cid, csv_bytes(("date", "description", "amount", "ref"), [(start, f"Synthetic {start}", "1.00", "")]),
                   f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    return ok(who, "statement_import", company_id=cid, source_id=src, account_id=acct, mapping_id=mapping,
              period_start=start, period_end=end, opening="0.00", closing="1.00")["statement_id"]


def coverage_exc(acct):
    return sorted((r[0], r[1], r[2]["period_from"], r[2]["period_to"]) for r in super_sql(
        "SELECT e.code, e.risk, e.evidence_refs FROM tfai_exception e JOIN tfai_statement s ON s.id = e.subject_id "
        "WHERE e.subject_type = 'STATEMENT' AND s.account_id = %s AND e.code LIKE 'COVERAGE_%%'", [acct]))


@pytest.mark.tid("T03-11")
def test_gap_and_overlap_raise_exceptions_for_the_account(fx):
    acct, m = account(fx, fx["A"])
    statement(fx, fx["A"], acct, m, "2026-03-01", "2026-03-31")
    assert coverage_exc(acct) == []  # one statement: nothing to compare
    statement(fx, fx["A"], acct, m, "2026-04-06", "2026-04-30")   # 5-day gap 04-01..04-05
    statement(fx, fx["A"], acct, m, "2026-04-20", "2026-05-31")   # overlap 04-20..04-30
    assert coverage_exc(acct) == [("COVERAGE_GAP", "MEDIUM", "2026-04-01", "2026-04-05"),
                                  ("COVERAGE_OVERLAP", "MEDIUM", "2026-04-20", "2026-04-30")]
    cov = ok(fx["u"]["OWNER-A"], "statement_coverage", company_id=fx["A"], account_id=acct)
    assert cov["gaps"] == [{"from": "2026-04-01", "to": "2026-04-05"}] and len(cov["overlaps"]) == 1
    statement(fx, fx["A"], acct, m, "2026-04-01", "2026-04-05")   # fills the gap: no new exception
    assert len(coverage_exc(acct)) == 2
    other, m2 = account(fx, fx["A"])  # another account is checked on its own
    statement(fx, fx["A"], other, m2, "2026-03-15", "2026-03-31")
    assert coverage_exc(other) == []


def test_contiguous_statements_raise_nothing(fx):
    acct, m = account(fx, fx["A"])
    for start, end in (("2026-01-01", "2026-01-31"), ("2026-02-01", "2026-02-28"), ("2026-03-01", "2026-03-31")):
        statement(fx, fx["A"], acct, m, start, end)
    assert coverage_exc(acct) == []


def test_cpa_works_each_client_company_separately(fx):
    u = fx["u"]
    mine = {c["company_id"]: c["role"] for c in ok(u["CPA-AB"], "company_list")["companies"]}
    assert mine == {str(fx["A"]): "CPA", str(fx["B"]): "CPA"}
    acct, m = account(fx, fx["B"])
    statement(fx, fx["B"], acct, m, "2026-06-01", "2026-06-30")
    wa = ok(u["CPA-AB"], "worklist", company_id=fx["A"])
    wb = ok(u["CPA-AB"], "worklist", company_id=fx["B"])
    assert (wa["company"]["company_id"], wb["company"]["company_id"]) == (str(fx["A"]), str(fx["B"]))
    assert acct in {b["account_id"] for b in wb["balances"]} and acct not in {b["account_id"] for b in wa["balances"]}
    assert code(u["CPA-AB"], "statement_coverage", company_id=fx["A"], account_id=acct) == "E-NOT-FOUND"
    assert code(u["OWNER-A"], "worklist", company_id=fx["B"]) == "E-NOT-FOUND"
