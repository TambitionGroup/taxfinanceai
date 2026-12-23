"""WP-04 increment C, K3: expected documents, coverage report, pipeline counts and company knowledge (FSD 1.0 Part B
FU-5, FU-16; YIN-002, YIN-005; TFAI-DEC-R1B-001).

The expected documents of a fiscal period come from the accepted settings: one statement per account and month (or
quarter, or period) from the account's baseline date, the ledger exports of the year, the filed-year documents of a
FINALIZED year. Each slot is RECEIVED, MISSING, DUPLICATE, OVERLAP, NOT_APPLICABLE (the user's mark with a reason) or
CAPABILITY_NOT_DELIVERED. Each gap is one exception, raised when a run closes and cleared by the rerun that no longer
finds it. Synthetic data only."""
import json
import uuid

import pytest

from .b19_world import BANK_MAP
from .conftest import super_sql
from .mcp import call, code, dok, ok, web_call
from .test_h1_sources import register
from .test_wp01_settings import Y2025, Y2026, account, fiscal, full, new_company, users  # noqa: F401
from .test_wp04_periods import accept, sql_error

MONTHS = [(f"2026-{m:02d}-01", f"2026-{m:02d}-{d:02d}")
          for m, d in ((1, 31), (2, 28), (3, 31), (4, 30), (5, 31), (6, 30), (7, 31), (8, 31), (9, 30), (10, 31),
                       (11, 30), (12, 31))]


def card(account_id, last4="7788", alias="Synthetic Visa"):
    return dict(account(account_id, last4, alias, "Synthetic Card Bank"), **{"F-061": "CREDIT_CARD"})


def world(fx, accounts):
    """A company with 2025 (FINALIZED) and 2026 (OPEN), the given S05 accounts and a statement mapping."""
    u = fx["u"]
    a = new_company(fx)
    # the opening balance entered in the settings is the one of the first statement (OPENING_BASELINE, UL-033)
    accept(u["OWNER-A"], a, full(fx, a, accounts=[{**x, "F-066": "10000.00"} for x in accounts]))
    smap = ok(u["OWNER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"cid": a, "map": smap}


def statement(fx, w, acct, start, end, opening=1_000_000, spend=12000):
    """One statement of the account; the line and the balances agree (BALANCED)."""
    u = fx["u"]
    csv = f"date,description,amount,ref\n{start},Synthetic purchase {uuid.uuid4().hex[:6]},-{spend / 100:.2f},\n"
    src = register(u["USER-A"], w["cid"], csv.encode(), f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    ok(u["USER-A"], "statement_import", company_id=w["cid"], source_id=src, account_id=acct, mapping_id=w["map"],
       period_start=start, period_end=end, opening=f"{opening / 100:.2f}", closing=f"{(opening - spend) / 100:.2f}")
    return src


def monthly(fx, w, acct, months):
    for i, (s, e) in enumerate(months):
        statement(fx, w, acct, s, e, opening=1_000_000 - 12000 * MONTHS.index((s, e)))


def trial_balance(fx, cid, rows, as_of, who="USER-A", **kw):
    """The ledger's trial balance as of a date (WP-04 increment D): rows of (code, name, debit, credit)."""
    u = fx["u"]
    csv = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{n},{d},{k}\n" for c, n, d, k in rows) + ",Total,,\n"
    src = register(u[who], cid, csv.encode(), f"tb-{uuid.uuid4().hex[:8]}.csv", "text/csv",
                   kind="LEDGER_SNAPSHOT")["source_id"]
    return ok(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src, as_of=as_of,
              columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"}, **kw)


LEDGER_KINDS = ("GL_DETAIL", "AR_AGING", "AP_AGING", "CHART_OF_ACCOUNTS")  # delivered by WP-06 A


def ledger_exports(fx, cid, as_of, kinds=LEDGER_KINDS, who="USER-A"):
    """The ledger's other year-end exports (WP-06 increment A): GL detail, AR and AP aging, chart of accounts."""
    u = fx["u"]
    # the GL export covers the fiscal year up to as_of (R1B-REV-011: the year slot needs every day of the year)
    shapes = {"GL_DETAIL": (f"General Ledger\n{as_of[:4]}-01-01 to {as_of}\nDate,Account,Debit,Credit\n{as_of},1000,10.00,\n",
                            {"date": "Date", "account": "Account", "debit": "Debit", "credit": "Credit"}),
              "AR_AGING": ("Customer,Total\nSynthetic client,10.00\n", {"party": "Customer", "total": "Total"}),
              "AP_AGING": ("Supplier,Total\nSynthetic supplier,10.00\n", {"party": "Supplier", "total": "Total"}),
              "CHART_OF_ACCOUNTS": ("Code,Name\n1000,Cash\n", {"code": "Code", "name": "Name"})}
    for k in kinds:
        csv, cols = shapes[k]
        src = register(u[who], cid, csv.encode(), f"{k.lower()}-{uuid.uuid4().hex[:8]}.csv", "text/csv",
                       kind="LEDGER_SNAPSHOT")["source_id"]
        # the GL export's header names its range, and so its as-of (the range is its coverage only from the header)
        extra = {} if k == "GL_DETAIL" else {"as_of": as_of}
        ok(u["OWNER-A"], "ledger_report_import", company_id=cid, source_id=src, kind=k, columns=cols, **extra)


def ledger_gap(kind, start="2026-01-01", end="2026-12-31"):
    return ("DOCUMENT_MISSING", {"expected_kind": kind, "period_from": start, "period_to": end})


def canon(x):
    return json.dumps(x, sort_keys=True)


def report(fx, cid, **kw):
    return ok(fx["u"]["OWNER-A"], "coverage_report", company_id=cid, **kw)


def slots(rep, kind="STATEMENT", acct=None):
    return [s for s in rep["slots"] if s["kind"] == kind and (acct is None or s["account_id"] == acct)]


def kind_row(rep, kind):
    return next(k for k in rep["kinds"] if k["kind"] == kind)


def gap_exceptions(cid, status="OPEN"):
    return super_sql("SELECT id, code, evidence_refs FROM tfai_exception WHERE company_id = %s "
                     "AND subject_type = 'FISCAL_PERIOD' AND status = %s ORDER BY raised_at, id", [cid, status])


def run_and_close(fx, cid, mode="CURRENT_YEAR", date="2026-06-15"):
    u = fx["u"]
    run = ok(u["OWNER-A"], "intake_run_start", company_id=cid, mode=mode, period_date=date)
    return ok(u["OWNER-A"], "intake_run_close", company_id=cid, run_id=run["run_id"])


# ---------------------------------------------------------------- YIN-002
@pytest.mark.req("YIN-002")
def test_a_missing_month_is_exactly_one_gap_and_the_rerun_clears_it(users):
    bank, visa = str(uuid.uuid4()), str(uuid.uuid4())
    w = world(users, [account(bank), card(visa)])
    cid = w["cid"]
    monthly(users, w, bank, [m for m in MONTHS if m[0] != "2026-03-01"])
    monthly(users, w, visa, MONTHS)
    rep = report(users, cid, period_date="2026-06-15")
    assert rep["period"]["label"] == "FY2026-12-31" and rep["as_of"]
    bs = slots(rep, acct=bank)
    assert [(s["slot_start"], s["slot_end"]) for s in bs] == MONTHS
    assert [s["slot_start"] for s in bs if s["state"] != "RECEIVED"] == ["2026-03-01"]
    assert bs[2]["state"] == "MISSING" and bs[2]["documents"] == [] and bs[2]["account_kind"] == "CHEQUING"
    assert {s["state"] for s in slots(rep, acct=visa)} == {"RECEIVED"}
    assert slots(rep, acct=visa)[0]["account_kind"] == "CREDIT_CARD"
    st = kind_row(rep, "STATEMENT")
    assert (st["expected"], st["received"], st["missing"], st["complete"]) == (24, 23, 1, False)
    # the ledger exports are expected and missing: the trial balance (increment D) and, since WP-06 A, GL detail,
    # aging and chart of accounts
    for k in ("TRIAL_BALANCE",) + LEDGER_KINDS:
        row = kind_row(rep, k)
        assert (row["expected"], row["missing"], row["delivered"], row["complete"]) == (1, 1, True, False), row
    assert "CPA_FINAL_STATEMENTS" not in [k["kind"] for k in rep["kinds"]]  # an OPEN year has no filed documents
    assert (rep["gaps"], rep["complete"]) == (6, False)  # March and the five ledger exports: exactly six gaps
    assert rep["pipeline"]["statements_expected"] == 24 and rep["pipeline"]["statements_complete"] == 23
    assert rep["pipeline"]["reconciliations"]["complete"] == 0
    # the report reads; the gap becomes an exception when a run closes
    assert gap_exceptions(cid) == []
    closed = run_and_close(users, cid)
    cov = closed["coverage"]
    assert (cov["gaps"], cov["complete"], cov["resolved"]) == (6, False, [])
    gaps = gap_exceptions(cid)
    tb_gap = ("DOCUMENT_MISSING", {"expected_kind": "TRIAL_BALANCE", "period_from": "2026-01-01",
                                   "period_to": "2026-12-31"})
    assert sorted([(g[1], g[2]) for g in gaps], key=canon) == sorted([
        ("DOCUMENT_MISSING", {"expected_kind": "STATEMENT", "account_id": bank, "period_from": "2026-03-01",
                              "period_to": "2026-03-31"}), tb_gap] + [ledger_gap(k) for k in LEDGER_KINDS], key=canon)
    march = next(g for g in gaps if g[2]["expected_kind"] == "STATEMENT")
    assert sorted(e["exception_id"] for e in report(users, cid, period_date="2026-06-15")["exceptions_open"]
                  if e["code"].startswith("DOCUMENT_")) == sorted(str(g[0]) for g in gaps)
    before = super_sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s", [cid])[0][0]
    # the March statement arrives; the rerun clears exactly that gap and raises nothing else
    statement(users, w, bank, *MONTHS[2], opening=1_000_000 - 12000 * 2)
    raised_by_import = super_sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s", [cid])[0][0] - before
    again = run_and_close(users, cid, mode="RE_INTAKE")
    assert again["coverage"]["resolved"] == [str(march[0])] and again["coverage"]["gaps"] == 5
    # the ledger gaps are kept, not raised again
    assert sorted([(g[1], g[2]) for g in gap_exceptions(cid)], key=canon) == sorted(
        [tb_gap] + [ledger_gap(k) for k in LEDGER_KINDS], key=canon)
    assert super_sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s", [cid])[0][0] == before + raised_by_import
    res = super_sql("SELECT status, resolution_reason FROM tfai_exception WHERE id = %s", [march[0]])[0]
    assert res == ("RESOLVED", "Coverage evaluation: the slot is RECEIVED")
    # the year-end trial balance arrives: its gap clears; then the other year-end exports (WP-06 A) clear theirs
    trial_balance(users, cid, [("1000", "Cash", "8560.00", "")], "2026-12-31")
    third = run_and_close(users, cid, mode="RE_INTAKE")
    assert third["coverage"]["gaps"] == 4 and len(gap_exceptions(cid)) == 4
    ledger_exports(users, cid, "2026-12-31")
    fourth = run_and_close(users, cid, mode="RE_INTAKE")
    assert fourth["coverage"]["gaps"] == 0 and gap_exceptions(cid) == [], gap_exceptions(cid)
    after = report(users, cid, period_date="2026-06-15")
    assert all(kind_row(after, k)["complete"] for k in ("STATEMENT", "TRIAL_BALANCE") + LEDGER_KINDS)
    assert after["gaps"] == 0 and after["complete"] is False  # payroll is not delivered yet (R5)


@pytest.mark.req("YIN-002")
def test_duplicate_overlap_partial_and_not_applicable_with_a_reason(users):
    u = users["u"]
    bank = str(uuid.uuid4())
    acct = dict(account(bank), **{"F-065": "2026-03-15"})  # the account's history starts mid-March
    w = world(users, [acct])
    cid = w["cid"]
    statement(users, w, bank, "2026-03-15", "2026-03-31")
    statement(users, w, bank, "2026-04-01", "2026-04-30")
    statement(users, w, bank, "2026-04-01", "2026-04-30", spend=13000)  # the same month, a different file
    statement(users, w, bank, "2026-05-01", "2026-05-20")
    statement(users, w, bank, "2026-05-15", "2026-05-31")
    statement(users, w, bank, "2026-06-01", "2026-06-20")  # June 21 to 30 is not covered
    rep = report(users, cid, period_date="2026-06-15")
    bs = {s["slot_start"]: s for s in slots(rep, acct=bank)}
    assert sorted(bs) == ["2026-03-15"] + [f"2026-{m:02d}-01" for m in range(4, 13)]  # nothing before the baseline
    assert bs["2026-03-15"]["slot_end"] == "2026-03-31" and bs["2026-03-15"]["state"] == "RECEIVED"
    assert bs["2026-04-01"]["state"] == "DUPLICATE" and len(bs["2026-04-01"]["documents"]) == 2
    assert bs["2026-05-01"]["state"] == "OVERLAP"
    assert (bs["2026-06-01"]["state"], bs["2026-06-01"]["detail"]) == ("MISSING", "PARTIAL")
    assert (bs["2026-07-01"]["state"], bs["2026-07-01"]["detail"]) == ("MISSING", None)
    closed = run_and_close(users, cid)
    codes = sorted((g[1], g[2]["period_from"]) for g in gap_exceptions(cid))
    assert codes == [("DOCUMENT_DUPLICATE", "2026-04-01")] + [("DOCUMENT_MISSING", "2026-01-01")] * 5 + [  # ledger
                     ("DOCUMENT_MISSING", "2026-06-01")] + [
        ("DOCUMENT_MISSING", f"2026-{m:02d}-01") for m in range(7, 13)] + [("DOCUMENT_OVERLAP", "2026-05-01")]
    assert closed["coverage"]["gaps"] == 14
    # the account was closed in July: the user marks July to December NOT_APPLICABLE with a reason
    july = {"company_id": cid, "period_date": "2026-06-15", "kind": "STATEMENT", "account_id": bank,
            "slot_start": "2026-07-01"}
    assert code(u["OWNER-A"], "expected_document_mark", **july) == "E-INPUT"  # a reason is required
    assert code(u["OWNER-A"], "expected_document_mark", **july, reason="   ") == "E-INPUT"
    assert code(u["OWNER-A"], "expected_document_mark", **dict(july, slot_start="2026-07-02"),
                reason="x") == "E-NOT-FOUND"
    assert code(u["OWNER-A"], "expected_document_mark", **july, action="DELETE", reason="x") == "E-INPUT"
    assert code(u["OWNER-A"], "expected_document_mark", **july, action="CLEAR") == "E-STATE-TRANSITION"
    m = dok(u["OWNER-A"], "expected_document_mark", **july, reason="Account closed on 2026-06-30")
    assert m["slot"]["state"] == "NOT_APPLICABLE" and m["slot"]["found"] == "MISSING"
    assert m["slot"]["mark"]["reason"] == "Account closed on 2026-06-30" and len(m["evaluation"]["resolved"]) == 1
    # the same mark again changes nothing; another reason is refused
    assert dok(u["OWNER-A"], "expected_document_mark", **july, reason="Account closed on 2026-06-30")["mark_id"] == m["mark_id"]
    assert code(u["OWNER-A"], "expected_document_mark", **july, reason="Another reason") == "E-STATE-TRANSITION"
    assert ("DOCUMENT_MISSING", "2026-07-01") not in [(g[1], g[2]["period_from"]) for g in gap_exceptions(cid)]
    # clearing the mark brings the gap back
    c = dok(u["OWNER-A"], "expected_document_mark", **july, action="CLEAR")
    assert c["slot"]["state"] == "MISSING" and c["slot"]["mark"] is None
    assert ("DOCUMENT_MISSING", "2026-07-01") in [(g[1], g[2]["period_from"]) for g in gap_exceptions(cid)]
    assert super_sql("SELECT count(*) FROM tfai_expected_mark WHERE company_id = %s", [cid]) == [(1,)]  # kept, withdrawn
    assert super_sql("SELECT action FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'EXPECTED_DOCUMENT%%' "
                     "ORDER BY id", [cid]) == [("EXPECTED_DOCUMENT_MARKED",), ("EXPECTED_DOCUMENT_MARK_CLEARED",)]
    assert "E-IMMUTABLE" in str(sql_error("UPDATE tfai_expected_mark SET withdrawn_at = now() WHERE company_id = %s",
                                          [cid], role="tfai_svc"))  # a withdrawn mark never changes
    assert "E-IMMUTABLE" in str(sql_error("UPDATE tfai_expected_mark SET reason = 'changed' WHERE company_id = %s",
                                          [cid]))


@pytest.mark.req("YIN-002")
def test_a_filed_year_expects_its_filed_documents_and_refuses_marks(users):
    u = users["u"]
    bank = str(uuid.uuid4())
    w = world(users, [dict(account(bank), **{"F-065": "2025-01-01", "F-067": "QUARTERLY"})])
    cid = w["cid"]
    rep = report(users, cid, period_date="2025-06-15")
    assert rep["period"]["status"] == "FINALIZED"
    assert [(s["slot_start"], s["slot_end"], s["due_rule"]) for s in slots(rep, acct=bank)] == [
        ("2025-01-01", "2025-03-31", "FISCAL_QUARTER"), ("2025-04-01", "2025-06-30", "FISCAL_QUARTER"),
        ("2025-07-01", "2025-09-30", "FISCAL_QUARTER"), ("2025-10-01", "2025-12-31", "FISCAL_QUARTER")]
    for k in ("CPA_FINAL_STATEMENTS", "T2_RETURN"):  # delivered by increment D (reference_register)
        assert (kind_row(rep, k)["expected"], kind_row(rep, k)["missing"], kind_row(rep, k)["delivered"]) == (1, 1, True)
    assert code(u["OWNER-A"], "expected_document_mark", company_id=cid, period_date="2025-06-15", kind="STATEMENT",
                account_id=bank, slot_start="2025-01-01", reason="x") == "E-PERIOD-FINALIZED"
    # OTHER: one slot for the whole period, received by any statement of the account
    w2 = world(users, [dict(account(bank2 := str(uuid.uuid4())), **{"F-067": "OTHER"})])
    assert [(s["slot_start"], s["slot_end"], s["state"]) for s in slots(report(users, w2["cid"], period_date="2026-01-01"))] \
        == [("2026-01-01", "2026-12-31", "MISSING")]
    statement(users, w2, bank2, "2026-02-01", "2026-04-30")
    assert slots(report(users, w2["cid"], period_date="2026-01-01"))[0]["state"] == "RECEIVED"
    # input
    assert code(u["OWNER-A"], "coverage_report", company_id=cid) == "E-PERIOD-NONE"
    assert code(u["OWNER-A"], "coverage_report", company_id=cid, period_date="2024-06-01") == "E-PERIOD-NONE"
    assert code(u["OWNER-A"], "coverage_report", company_id=cid, period_id=str(uuid.uuid4())) == "E-NOT-FOUND"
    # another company's owner sees nothing of this one
    assert call(u["OWNER-B"], "coverage_report", company_id=cid, period_date="2025-06-15")["ok"] is False


# ---------------------------------------------------------------- YIN-005
@pytest.mark.req("YIN-005")
def test_the_pipeline_counts_follow_the_documents_of_the_year(users):
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    cid = w["cid"]
    monthly(users, w, bank, MONTHS[:3])
    # a statement of the earlier year (its closing is January's opening) is not counted in 2026
    statement(users, w, bank, "2025-12-01", "2025-12-31", opening=1_012_000)
    pipe = report(users, cid, period_date="2026-06-15")["pipeline"]
    assert (pipe["documents_received"], pipe["statements_expected"], pipe["statements_complete"]) == (3, 12, 3)
    # each CSV statement is read by the K3 parser; its values are VALIDATED by the balance and continuity checks
    assert pipe["extractions_confirmed"] == 3
    assert (pipe["proposals"], pipe["proposals_approved"], pipe["proposals_posted"], pipe["proposals_verified"],
            pipe["workpapers"]) == (0, 0, 0, 0, 0)
    assert pipe["cpa_package"] == {"state": "NOT_YET_AVAILABLE", "delivered_by": "R2"}
    earlier = report(users, cid, period_date="2025-06-15")["pipeline"]
    assert (earlier["documents_received"], earlier["extractions_confirmed"]) == (1, 1)


@pytest.mark.req("YIN-005")
def test_company_knowledge_is_regenerated_from_its_own_evidence_and_never_crosses_companies(users):
    u = users["u"]
    bank_a, bank_b = str(uuid.uuid4()), str(uuid.uuid4())
    a = world(users, [account(bank_a, alias="Operating A")])
    b_cid = new_company(users, owner="OWNER-B")
    accept(u["OWNER-B"], b_cid, full(users, b_cid, who="OWNER-B", accounts=[account(bank_b, "0099", "Operating B")]))
    assert code(u["OWNER-A"], "knowledge_get", company_id=a["cid"]) == "E-NOT-FOUND"  # nothing generated yet
    k1 = ok(u["OWNER-A"], "knowledge_regenerate", company_id=a["cid"])
    k2 = ok(u["OWNER-A"], "knowledge_regenerate", company_id=a["cid"])
    assert (k1["version_no"], k1["changed"]) == (1, True)
    assert (k2["version_no"], k2["changed"], k2["content_sha256"], k2["content"]) == (
        1, False, k1["content_sha256"], k1["content"])
    assert [x["account_id"] for x in k1["content"]["accounts"]] == [bank_a]
    assert k1["content"]["accounts"][0]["statement_frequency"] == "MONTHLY"
    assert [p["label"] for p in k1["content"]["periods"]] == ["FY2025-12-31", "FY2026-12-31"]
    assert k1["content"]["expected_profile"]["FY2026-12-31"]["STATEMENT"] == 12
    # new evidence gives a new version; the old one stays readable
    statement(users, a, bank_a, *MONTHS[0])
    k3 = ok(u["OWNER-A"], "knowledge_regenerate", company_id=a["cid"])
    assert (k3["version_no"], k3["changed"]) == (2, True) and k3["content_sha256"] != k1["content_sha256"]
    assert ok(u["OWNER-A"], "knowledge_get", company_id=a["cid"], version_no=1)["content_sha256"] == k1["content_sha256"]
    assert ok(u["OWNER-A"], "knowledge_get", company_id=a["cid"])["version_no"] == 2
    assert code(u["OWNER-A"], "knowledge_get", company_id=a["cid"], version_no="1") == "E-INPUT"
    # company B: its own knowledge only; A's is not reachable from B's context
    kb = ok(u["OWNER-B"], "knowledge_regenerate", company_id=b_cid)
    assert [x["account_id"] for x in kb["content"]["accounts"]] == [bank_b]
    assert bank_a not in json.dumps(kb) and str(a["cid"]) not in json.dumps(kb)
    assert call(u["OWNER-B"], "knowledge_get", company_id=a["cid"])["ok"] is False
    assert call(u["OWNER-B"], "knowledge_regenerate", company_id=a["cid"])["ok"] is False
    assert super_sql("SELECT count(*) FROM tfai_company_knowledge WHERE company_id = %s", [a["cid"]]) == [(2,)]
    assert "E-IMMUTABLE" in str(sql_error("UPDATE tfai_company_knowledge SET generated_at = now() WHERE company_id = %s",
                                          [a["cid"]]))
    assert sql_error("SELECT * FROM tfai_company_knowledge", None, role="tfai_app").sqlstate == "42501"


# ---------------------------------------------------------------- R1B-REV-012: the user's decision, in the web app
@pytest.mark.req("YIN-002")
def test_an_ai_host_only_proposes_a_mark_and_the_user_confirms_it_in_the_web_app(users):
    """R1B-REV-012: expected_document_mark is the user's decision. Over MCP it answers AWAITING_USER_CONFIRMATION
    after a dry run (nothing changes, a refusal comes back at once); the user confirms the decision in the web view
    Decisions with the hash shown. MCP cannot confirm it; a decision whose subject changed is refused as stale; a
    declined decision does nothing; the same proposal while pending is the same decision."""
    u = users["u"]
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    cid = w["cid"]
    july = {"company_id": cid, "period_date": "2026-06-15", "kind": "STATEMENT", "account_id": bank,
            "slot_start": "2026-07-01"}
    assert code(u["OWNER-A"], "expected_document_mark", **july) == "E-INPUT"  # the dry run refuses at once
    assert super_sql("SELECT count(*) FROM tfai_user_decision WHERE company_id = %s", [cid]) == [(0,)]
    p = ok(u["OWNER-A"], "expected_document_mark", **july, reason="Account closed on 2026-06-30")
    assert (p["outcome"], p["tool"], p["state"], p["subject_current"]) == (
        "AWAITING_USER_CONFIRMATION", "expected_document_mark", "PENDING", "UNCHANGED")
    assert p["preview"]["slot"]["state"] == "NOT_APPLICABLE" and "mark" not in p["subject"]  # no mark yet
    assert super_sql("SELECT count(*) FROM tfai_expected_mark WHERE company_id = %s", [cid]) == [(0,)]  # nothing yet
    assert ok(u["OWNER-A"], "expected_document_mark", **july, reason="Account closed on 2026-06-30")["decision_id"] == \
        p["decision_id"]  # the same request while pending
    listed = ok(u["OWNER-A"], "decision_list", company_id=cid)["decisions"]
    assert [d["decision_id"] for d in listed] == [p["decision_id"]]
    # MCP cannot confirm or decline; the web channel can, with the hash shown
    args = {"company_id": cid, "decision_id": p["decision_id"], "decision_sha256": p["decision_sha256"]}
    assert code(u["OWNER-A"], "decision_confirm", **args) == "E-USER-ACTION-REQUIRED"
    assert code(u["OWNER-A"], "decision_decline", company_id=cid, decision_id=p["decision_id"]) == "E-USER-ACTION-REQUIRED"
    res = web_call(u["OWNER-A"], "decision_confirm", **dict(args, decision_sha256="0" * 64))
    assert (res["ok"], res["code"]) == (False, "E-DECISION-CHANGED")
    m = web_call(u["OWNER-A"], "decision_confirm", **args)
    assert m["ok"] is True and m["decision"] == "CONFIRMED" and m["slot"]["state"] == "NOT_APPLICABLE"
    assert super_sql("SELECT count(*) FROM tfai_expected_mark WHERE company_id = %s AND withdrawn_at IS NULL",
                     [cid]) == [(1,)]
    res = web_call(u["OWNER-A"], "decision_confirm", **args)
    assert (res["ok"], res["code"]) == (False, "E-STATE-TRANSITION")  # once only
    # a mark proposed while another changes the slot is stale at confirmation
    again = ok(u["OWNER-A"], "expected_document_mark", **july, action="CLEAR")
    other = ok(u["OWNER-A"], "expected_document_mark", **dict(july, slot_start="2026-08-01"), reason="Closed")
    dok(u["OWNER-A"], "expected_document_mark", **july, action="CLEAR",
        reason="Cleared at once")  # another input (CLEAR ignores a reason): the slot changes under the first proposal
    assert {d["decision_id"]: d["subject_current"] for d in ok(u["OWNER-A"], "decision_list",
                                                                company_id=cid)["decisions"]}[again["decision_id"]] \
        == "CHANGED"
    res = web_call(u["OWNER-A"], "decision_confirm", company_id=cid, decision_id=again["decision_id"],
                   decision_sha256=again["decision_sha256"])
    assert (res["ok"], res["code"]) == (False, "E-DECISION-STALE")
    # declined: nothing is done
    d = web_call(u["OWNER-A"], "decision_decline", company_id=cid, decision_id=other["decision_id"], reason="Not closed")
    assert (d["ok"], d["state"]) == (True, "DECLINED")
    assert super_sql("SELECT count(*) FROM tfai_expected_mark WHERE company_id = %s AND slot_start = '2026-08-01'",
                     [cid]) == [(0,)]
    assert super_sql("SELECT action FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'USER_DECISION%%' "
                     "ORDER BY id", [cid])[-1] == ("USER_DECISION_DECLINED",)
    # another company's decision is not reachable; a confirmed decision never changes
    b = new_company(users, owner="OWNER-B")
    res = web_call(u["OWNER-B"], "decision_confirm", company_id=b, decision_id=again["decision_id"],
                   decision_sha256=again["decision_sha256"])
    assert res["ok"] is False
    assert "E-IMMUTABLE" in str(sql_error("UPDATE tfai_user_decision SET reason = 'x' WHERE company_id = %s", [cid],
                                          role="tfai_svc"))
