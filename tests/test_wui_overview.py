"""The corrections of the walkthrough as the user in the database (migration 0031; FSD 1.0 Part B FU-11, FU-16, FU-17,
FU-21): the overview of one company, the checklist's year and facts from the confirmed settings, the opening baseline
of an account, the missing periods, and refusals and names a person can read. Synthetic data only."""
from __future__ import annotations

import uuid

import pytest

from .conftest import super_sql
from .mcp import call, code, ok, web_call
from .test_wp01_settings import account, full, new_company, users  # noqa: F401
from .test_wp04_coverage import MONTHS, monthly, report, statement, world
from .test_wp04_periods import accept
from .test_h1_sources import register


@pytest.mark.req("UI-001")
def test_the_overview_shows_documents_months_and_accounts_of_one_company(users):
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    monthly(users, w, bank, [MONTHS[0], MONTHS[2]])
    register(users["u"]["USER-A"], w["cid"], b"%PDF-1.4 synthetic", "letter.pdf", "application/pdf")
    v = ok(users["u"]["OWNER-A"], "worklist", company_id=w["cid"])["overview"]
    assert (v["documents"]["received"], v["documents"]["unread"]) == (3, 1)
    # March waits for the user (its opening is not January's closing); the Confirmation page lists the same documents
    assert [d["state"] for d in v["documents"]["latest"]] == ["NOT_READ", "TO_CONFIRM", "READ"]
    waits = ok(users["u"]["OWNER-A"], "extraction_get", company_id=w["cid"], review="NEEDS_CONFIRMATION")["records"]
    assert [r["source_id"] for r in waits] == [d["source_id"] for d in v["documents"]["latest"] if d["state"] == "TO_CONFIRM"]
    year = v["years"][0]
    assert (year["start"], year["end"], year["status"]) == ("2026-01-01", "2026-12-31", "OPEN")
    row = next(r for r in year["rows"] if r["account_id"] == bank)
    assert row["name"] == "Chequing"
    assert [s["state"] for s in row["slots"]][:3] == ["RECEIVED", "MISSING", "RECEIVED"]
    acct = next(a for a in v["accounts"] if a["account_id"] == bank)
    assert (acct["last_statement"], acct["currency"]) == (MONTHS[2][1], "CAD") and isinstance(acct["closing_minor"], int)
    # the Home page reads it over the web channel; another company's owner reads nothing
    assert web_call(users["u"]["OWNER-A"], "worklist", company_id=w["cid"])["overview"]["documents"]["received"] == 3
    assert call(users["u"]["OWNER-B"], "worklist", company_id=w["cid"])["ok"] is False


@pytest.mark.req("YIN-002")
def test_the_coverage_of_an_account_names_the_periods_without_a_statement(users):
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    monthly(users, w, bank, [MONTHS[0], MONTHS[2]])
    c = ok(users["u"]["OWNER-A"], "statement_coverage", company_id=w["cid"], account_id=bank)
    assert {"from": MONTHS[1][0], "to": MONTHS[1][1]} in c["missing_periods"]
    assert not any(p["from"] in (MONTHS[0][0], MONTHS[2][0]) for p in c["missing_periods"])


@pytest.mark.req("BNK-002")
def test_the_first_statement_is_compared_with_the_opening_balance_of_the_settings(users):
    def first(opening, baseline="10000.00", start="2026-01-01"):
        bank = str(uuid.uuid4())
        cid = new_company(users)
        accept(users["u"]["OWNER-A"], cid, full(users, cid, accounts=[{**account(bank), "F-065": start, "F-066": baseline}]))
        w = {"cid": cid, "map": world_map(users, cid)}
        statement(users, w, bank, *MONTHS[0], opening=opening)
        return super_sql("SELECT evidence_refs FROM tfai_exception WHERE company_id = %s AND code = 'CONTINUITY_GAP'", [cid])
    assert first(1_000_000) == []
    refs = first(1_000_100)
    assert len(refs) == 1
    r = refs[0][0]
    assert (r["check"], r["opening_minor"], r["settings_opening_minor"], r["difference_minor"], r["currency"]) == (
        "OPENING_BASELINE", 1_000_100, 1_000_000, 100, "CAD")
    assert first(1_000_100, start="2025-12-01") == []  # a baseline of another day says nothing about this statement


def world_map(users, cid):
    from .b19_world import BANK_MAP
    return ok(users["u"]["OWNER-A"], "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]


@pytest.mark.req("TAX-002")
def test_the_ontario_checklist_takes_year_and_facts_from_the_confirmed_settings(users):
    w = world(users, [account(str(uuid.uuid4()))])
    own = users["u"]["OWNER-A"]
    none = ok(own, "checklist_ontario", company_id=w["cid"])
    assert (none["status"], none["known_years"]) == ("BLOCKED", [2025, 2026])
    r = ok(own, "checklist_ontario", company_id=w["cid"], tax_year="2026")
    assert not {"ccpc_status", "hst_registered"} & set(r.get("missing_facts") or [])


@pytest.mark.req("YIN-005")
def test_the_pipeline_counts_undated_documents_and_reconciled_months(users):
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    monthly(users, w, bank, MONTHS[:1])
    register(users["u"]["USER-A"], w["cid"], b"%PDF-1.4 synthetic undated", "undated.pdf", "application/pdf")
    pipe = report(users, w["cid"], period_date="2026-06-15")["pipeline"]
    assert (pipe["documents_received"], pipe["documents_undated"]) == (1, 1)
    assert pipe["reconciliations"] == {"complete": 0, "expected": 12}


@pytest.mark.req("YIN-005")
def test_a_refusal_of_the_company_knowledge_says_what_to_do(users):
    w = world(users, [account(str(uuid.uuid4()))])
    own = users["u"]["OWNER-A"]
    r = call(own, "knowledge_get", company_id=w["cid"])
    assert (r["code"], r["reason"]) == ("E-NOT-FOUND", "NOT_GENERATED_YET_USE_KNOWLEDGE_REGENERATE")
    r = call(own, "knowledge_get", company_id=w["cid"], version_no=9)
    assert (r["code"], r["field"]) == ("E-NOT-FOUND", "version_no")
    assert code(own, "knowledge_get", company_id=w["cid"], version_no="x") == "E-INPUT"
