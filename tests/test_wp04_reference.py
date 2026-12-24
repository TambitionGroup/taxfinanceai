"""WP-04 increment D, K3: reference documents of filed years, trial balances and the opening baseline (FSD 1.0 Part B
FU-16, FU-20; SET-011, LED-003, TAX-003, TAX-025, YIN-004; TFAI-DEC-R1B-001).

A filed return, its notices and the CPA-final statements are read like any document and registered as reference
records of the fiscal period of their own period_end value; they are never changed. The trial balance of the ledger as
of the day before an open year starts is compared, per account, with the prior year's CPA-final statements: AGREED,
DIFFERENCE (one HIGH exception, reported once) or UNVERIFIED (with the reason). Synthetic data only."""
import hashlib
import uuid

import pytest

from .b19_world import Inst
from .conftest import super_sql, synth_email
from .mcp import call, code, ok, web_call
from .test_h1_sources import register
from .test_wp01_settings import account, full, new_company, users  # noqa: F401
from .test_wp04_coverage import kind_row, report, run_and_close, trial_balance
from .test_wp04_periods import accept, sql_error

KIND_EVIDENCE = {"TAX_RETURN": ["return header", "tax year end"],
                 "ASSESSMENT_NOTICE": ["notice header", "tax year end"],
                 "CPA_FINAL_STATEMENTS": ["accountant's report", "balance sheet"]}


def filed_company(fx, accounts=None):
    """A company with 2025 (FINALIZED) and 2026 (OPEN)."""
    u = fx["u"]
    a = new_company(fx)
    accept(u["OWNER-A"], a, full(fx, a, **({"accounts": accounts} if accounts else {})))
    return a


def val(key, value, line=1):
    return {"key": key, "value": value, "locator": {"page": 1, "line": line}, "confidence": 0.97}


def pdf(fx, cid, label):
    data = f"%PDF-1.4 synthetic {label} {uuid.uuid4().hex}".encode()
    res = register(fx["u"]["USER-A"], cid, data, f"{label}-{uuid.uuid4().hex[:6]}.pdf", "application/pdf",
                   text=f"Synthetic {label}")
    copy = super_sql("SELECT copy_file_id FROM tfai_source_record WHERE id = %s", [res["source_id"]])[0][0]
    return {"source_id": res["source_id"], "copy_file_id": copy, "sha256": hashlib.sha256(data).hexdigest()}


def read(fx, cid, src, kind, values, confirm=True, **over):
    """A host reading of a filed document; its values confirmed by the user in the web view unless told not to."""
    u = fx["u"]
    body = {"company_id": cid, "source_id": src["source_id"], "copy_file_id": src["copy_file_id"], "host": "claude",
            "model": "synthetic-model-1", "observed_sha256": src["sha256"],
            "classification": {"kind": kind, "evidence": KIND_EVIDENCE[kind]}, "values": values}
    body.update(over)
    rec = call(u["OWNER-A"], "extraction_submit", **body)
    if not rec.get("ok") or rec.get("outcome") == "CONFLICT" or not confirm:
        return rec
    res = web_call(u["OWNER-A"], "extraction_confirm", company_id=cid, record_id=rec["record_id"],
                   decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                              for v in rec["values"] if v["present"]])
    assert res["ok"] is True, res
    return rec


def cpa_values(period_end="2025-12-31", lines=(("1000", "Cash", "10000.00"), ("1200", "Receivables", "2500.00"),
                                             ("2400", "Shareholder loan", "-1200.00"))):
    out = [val("period_end", period_end)]
    for n, (c, name, amt) in enumerate(lines, 1):
        out += [val(f"line.{n}.account_code", c, 10 + n), val(f"line.{n}.account_name", name, 10 + n),
                val(f"line.{n}.amount", amt, 10 + n)]
    return out


def filed(fx, cid, kind, values, doc_type, **kw):
    """Read, confirm and register one filed document; returns (registration, record, source)."""
    src = pdf(fx, cid, kind.lower())
    rec = read(fx, cid, src, kind, values, **kw)
    assert rec["ok"] is True, rec
    reg = ok(fx["u"]["OWNER-A"], "reference_register", company_id=cid, record_id=rec["record_id"],
             document_type=doc_type)
    return reg, rec, src


def baseline(fx, cid, date="2026-03-01"):
    return ok(fx["u"]["OWNER-A"], "opening_baseline_get", company_id=cid, period_date=date)


def evaluate(fx, cid, date="2026-03-01"):
    return ok(fx["u"]["OWNER-A"], "opening_baseline_evaluate", company_id=cid, period_date=date)


def by_code(rows):
    return {r["account_code"]: r for r in rows}


def exceptions(cid, code_):
    return super_sql("SELECT id::text, risk, status, evidence_refs, subject_type, subject_id::text, resolution_reason "
                     "FROM tfai_exception WHERE company_id = %s AND code = %s ORDER BY raised_at, id", [cid, code_])


SET011_TB = [("1000", "Cash", "10000.00", ""), ("1200", "Receivables", "2450.00", ""),
             ("3000", "Retained earnings", "", "12450.00")]


def set011(fx, accounts=None):
    """The SET-011 fixture: CPA-final cash 10,000.00, receivables 2,500.00, shareholder loan 1,200.00 credit; the
    ledger's trial balance as of 2025-12-31 cash 10,000.00, receivables 2,450.00, no loan row."""
    cid = filed_company(fx, accounts)
    reg, rec, src = filed(fx, cid, "CPA_FINAL_STATEMENTS", cpa_values(), "CPA_FINAL_STATEMENTS")
    tb = trial_balance(fx, cid, SET011_TB, "2025-12-31")
    return {"cid": cid, "cpa": reg, "cpa_record": rec, "cpa_source": src, "tb": tb}


# ---------------------------------------------------------------- SET-011, LED-003, YIN-004
@pytest.mark.req("SET-011")
@pytest.mark.req("LED-003")
@pytest.mark.req("YIN-004")
def test_the_opening_baseline_compares_each_account_and_reports_a_difference_once(users):
    u = users["u"]
    late = str(uuid.uuid4())
    w = set011(users, accounts=[dict(account(late), **{"F-065": "2026-04-01"})])
    cid = w["cid"]
    assert (w["cpa"]["outcome"], w["cpa"]["period"], w["cpa"]["document_type"]) == ("RECORDED", "FY2025-12-31",
                                                                           "CPA_FINAL_STATEMENTS")
    assert (w["tb"]["outcome"], w["tb"]["row_count"], w["tb"]["period"]) == ("RECORDED", 3, "FY2025-12-31")
    assert w["tb"]["post_finalization_exception_id"] is None
    # nothing evaluated yet
    assert baseline(users, cid)["rows"] == [] and baseline(users, cid)["summary"]["evaluation_no"] is None
    ev = evaluate(users, cid)
    assert (ev["period"], ev["prior_period"], ev["evaluation_no"], ev["changed"], ev["missing"]) == (
        "FY2026-12-31", "FY2025-12-31", 1, True, None)
    assert ev["summary"] == {"evaluation_no": 1, "agreed": 1, "difference": 1, "unverified": 2,
                             "differences_open": 1}, ev["summary"]
    rows = by_code(baseline(users, cid)["rows"])
    assert set(rows) == {"1000", "1200", "2400", "3000"}
    cash, rec, loan, re_ = rows["1000"], rows["1200"], rows["2400"], rows["3000"]
    # each row shows both values and both sources
    assert (cash["state"], cash["cpa_final_minor"], cash["ledger_opening_minor"], cash["difference_minor"]) == (
        "AGREED", 1_000_000, 1_000_000, None)
    for r in (cash, rec):
        assert r["cpa_source_id"] == w["cpa_source"]["source_id"] and r["cpa_reference_id"] == w["cpa"]["reference_id"]
        assert r["ledger_report_id"] == w["tb"]["trial_balance_id"] and r["ledger_source_id"]
        assert r["cpa_value_id"] and r["account_name"] in ("Cash", "Receivables")
        # LED-006 (WP-06 F): the trial-balance figure shows its export's as-of, age and coverage
        b = r["ledger_basis"]
        assert (b["source"], b["report_id"], b["kind"]) == ("LEDGER_REPORT", r["ledger_report_id"], "TRIAL_BALANCE"), b
        assert b["coverage"] == {"to": b["as_of"], "basis": "POINT_IN_TIME"} and isinstance(b["age_days"], int), b
    assert (rec["state"], rec["cpa_final_minor"], rec["ledger_opening_minor"], rec["difference_minor"]) == (
        "DIFFERENCE", 250_000, 245_000, 5_000)
    assert (loan["state"], loan["reason"], loan["cpa_final_minor"], loan["ledger_opening_minor"]) == (
        "UNVERIFIED", "NO_LEDGER_ROW", -120_000, None)
    assert "ledger_basis" not in loan  # no ledger figure, no basis
    assert loan["cpa_source_id"] == w["cpa_source"]["source_id"] and loan["ledger_source_id"] is None
    assert (re_["state"], re_["reason"], re_["cpa_final_minor"], re_["ledger_opening_minor"]) == (
        "UNVERIFIED", "NO_CPA_FINAL_LINE", None, -1_245_000)
    # LED-003: one HIGH exception per difference, with both values and both sources, at the top of the worklist
    exc = exceptions(cid, "OPENING_DIFFERENCE")
    assert len(exc) == 1 and exc[0][1:3] == ("HIGH", "OPEN") and rec["exception_id"] == exc[0][0]
    assert exc[0][3] == {"account_code": "1200", "cpa_final_minor": 250_000, "ledger_opening_minor": 245_000,
                         "difference_minor": 5_000, "reference_id": w["cpa"]["reference_id"],
                         "trial_balance_id": w["tb"]["trial_balance_id"]}
    assert exc[0][4] == "FISCAL_PERIOD" and ev["difference_exceptions"] == [exc[0][0]]
    wl = ok(u["OWNER-A"], "worklist", company_id=cid)["exceptions"]
    assert wl["open"][0]["exception_id"] == exc[0][0], wl["open"][:3]
    # YIN-004: a second evaluation, and an intake run close, find the same result: no new row, no second exception
    again = evaluate(users, cid)
    assert (again["evaluation_no"], again["changed"], again["difference_exceptions"]) == (1, False, [exc[0][0]])
    closed = run_and_close(users, cid)
    assert closed["opening_baseline"]["changed"] is False and closed["opening_baseline"]["evaluation_no"] == 1
    assert len(exceptions(cid, "OPENING_DIFFERENCE")) == 1
    assert super_sql("SELECT count(*) FROM tfai_opening_baseline WHERE company_id = %s", [cid]) == [(4,)]
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s "
                     "AND action = 'OPENING_BASELINE_EVALUATED'", [cid]) == [(1,)]
    # no tax figure is recomputed: the reference keeps its version
    assert super_sql("SELECT values_sha256 FROM tfai_reference_document WHERE id = %s",
                     [w["cpa"]["reference_id"]]) == [(w["cpa"]["values_sha256"],)]
    # SET-011: the coverage report discloses the opening baseline and the months before an account's baseline date
    cov = report(users, cid, period_date="2026-03-01")
    assert cov["opening_baseline"] == ev["summary"]
    assert cov["before_baseline"] == [{"account_id": late, "alias": "Chequing", "baseline_date": "2026-04-01",
                                       "from": "2026-01-01", "to": "2026-03-31", "state": "BEFORE_BASELINE",
                                       "disclosure": "Statements before the baseline date are not expected: backfill "
                                                     "them or disclose the incompleteness"}]
    assert exc[0][0] in [e["exception_id"] for e in cov["exceptions_open"]]
    # the filed year is never re-evaluated
    assert code(u["OWNER-A"], "opening_baseline_evaluate", company_id=cid, period_date="2025-06-01") == \
        "E-PERIOD-FINALIZED"
    # the filed year's coverage: its trial balance and CPA-final statements are received, its return missing
    filed_cov = report(users, cid, period_date="2025-06-01")
    assert kind_row(filed_cov, "TRIAL_BALANCE")["received"] == 1
    assert kind_row(filed_cov, "CPA_FINAL_STATEMENTS")["received"] == 1
    assert kind_row(filed_cov, "T2_RETURN")["missing"] == 1


@pytest.mark.req("LED-003")
@pytest.mark.req("TAX-003")
def test_a_corrected_trial_balance_of_a_filed_year_is_raised_and_clears_the_difference(users):
    w = set011(users)
    cid = w["cid"]
    first = evaluate(users, cid)
    diff = first["difference_exceptions"][0]
    # the ledger was corrected: the filed year's trial balance changed after finalization
    fixed = trial_balance(users, cid, [("1000", "Cash", "10000.00", ""), ("1200", "Receivables", "2500.00", ""),
                                       ("2400", "Shareholder loan", "", "1200.00"),
                                       ("3000", "Retained earnings", "", "11300.00")], "2025-12-31")
    pfc = exceptions(cid, "POST_FINALIZATION_CHANGE")
    assert len(pfc) == 1 and pfc[0][0] == fixed["post_finalization_exception_id"] and pfc[0][1:3] == ("HIGH", "OPEN")
    assert pfc[0][3] == {"trial_balance_id": fixed["trial_balance_id"],
                         "previous_trial_balance_id": w["tb"]["trial_balance_id"]}
    assert pfc[0][4] == "FISCAL_PERIOD"
    # two trial balances of the same date with other figures: the filed year shows a duplicate
    assert kind_row(report(users, cid, period_date="2025-06-01"), "TRIAL_BALANCE")["duplicate"] == 1
    ev = evaluate(users, cid)
    assert (ev["evaluation_no"], ev["changed"], ev["resolved"], ev["difference_exceptions"]) == (2, True, [diff], [])
    assert ev["summary"] == {"evaluation_no": 2, "agreed": 3, "difference": 0, "unverified": 1, "differences_open": 0}
    rows = by_code(baseline(users, cid)["rows"])
    assert rows["1200"]["state"] == rows["2400"]["state"] == "AGREED"
    assert rows["1200"]["ledger_report_id"] == fixed["trial_balance_id"]
    res = exceptions(cid, "OPENING_DIFFERENCE")
    assert [(x[0], x[2], x[6]) for x in res] == [(diff, "RESOLVED",
                                                  "Opening baseline evaluation: the difference no longer holds")]
    # the earlier evaluation is kept
    assert super_sql("SELECT evaluation_no, state FROM tfai_opening_baseline WHERE company_id = %s "
                     "AND account_code = '1200' ORDER BY evaluation_no", [cid]) == [(1, "DIFFERENCE"), (2, "AGREED")]


@pytest.mark.req("LED-003")
@pytest.mark.req("YIN-004")
def test_a_difference_the_user_explained_is_not_raised_again(users):
    u = users["u"]
    w = set011(users)
    cid = w["cid"]
    diff = evaluate(users, cid)["difference_exceptions"][0]
    ok(u["OWNER-A"], "exception_resolve", company_id=cid, exception_id=diff,
       reason="Synthetic: the receivable was written down after the CPA's statements",
       evidence="Synthetic: the write-down memo")
    again = evaluate(users, cid)
    assert (again["changed"], again["difference_exceptions"], again["resolved"]) == (False, [diff], [])
    assert again["summary"]["differences_open"] == 0
    assert len(exceptions(cid, "OPENING_DIFFERENCE")) == 1


@pytest.mark.req("SET-011")
def test_a_missing_side_leaves_the_baseline_unverified_with_the_reason(users):
    u = users["u"]
    # no trial balance and no CPA-final statements: nothing to compare, nothing stored
    cid = filed_company(users)
    ev = evaluate(users, cid)
    assert (ev["missing"], ev["evaluation_no"], ev["changed"], ev["summary"]["unverified"]) == ("BOTH", None, False, 0)
    # the CPA-final statements only: every line UNVERIFIED, no opening trial balance
    filed(users, cid, "CPA_FINAL_STATEMENTS", cpa_values(), "CPA_FINAL_STATEMENTS")
    ev = evaluate(users, cid)
    assert ev["missing"] == "OPENING_TRIAL_BALANCE" and ev["summary"]["unverified"] == 3
    assert {r["reason"] for r in baseline(users, cid)["rows"]} == {"NO_OPENING_TRIAL_BALANCE"}
    # an unconfirmed CPA value is never compared
    cid2 = filed_company(users)
    filed(users, cid2, "CPA_FINAL_STATEMENTS", cpa_values(), "CPA_FINAL_STATEMENTS", confirm=False)
    trial_balance(users, cid2, SET011_TB, "2025-12-31")
    rows = by_code(evaluate(users, cid2) and baseline(users, cid2)["rows"])
    assert {rows[c]["reason"] for c in ("1000", "1200", "2400")} == {"CPA_VALUE_UNCONFIRMED"}
    assert rows["1000"]["cpa_final_minor"] is None and exceptions(cid2, "OPENING_DIFFERENCE") == []
    # two CPA-final statements for one year: the baseline is not decided between them
    filed(users, cid2, "CPA_FINAL_STATEMENTS", cpa_values(), "CPA_FINAL_STATEMENTS")
    assert {r["reason"] for r in evaluate(users, cid2) and baseline(users, cid2)["rows"]} == {"MORE_THAN_ONE_CPA_FINAL"}
    assert code(u["OWNER-A"], "opening_baseline_get", company_id=cid2, period_date="2031-01-01") == "E-PERIOD-NONE"


# ---------------------------------------------------------------- TAX-003, TAX-025
@pytest.mark.req("TAX-003")
@pytest.mark.req("TAX-025")
def test_returns_notices_and_carryforwards_are_linked_references_that_never_change(users):
    u = users["u"]
    cid = filed_company(users)
    ret, ret_rec, ret_src = filed(users, cid, "TAX_RETURN",
                                  [val("period_end", "2025-12-31"), val("carryforward.1.kind", "NON_CAPITAL_LOSS", 20),
                                   val("carryforward.1.amount", "3400.00", 20)], "TAX_RETURN")
    noa, _, _ = filed(users, cid, "ASSESSMENT_NOTICE", [val("period_end", "2025-12-31")], "ASSESSMENT")
    rea, _, rea_src = filed(users, cid, "ASSESSMENT_NOTICE",
                            [val("period_end", "2025-12-31"), val("carryforward.1.kind", "NON_CAPITAL_LOSS", 30),
                             val("carryforward.1.amount", "3100.00", 30)], "REASSESSMENT")
    cpa, _, cpa_src = filed(users, cid, "CPA_FINAL_STATEMENTS", cpa_values(), "CPA_FINAL_STATEMENTS")
    assert {r["period"] for r in (ret, noa, rea, cpa)} == {"FY2025-12-31"}
    # return <- assessment <- reassessment
    a1 = ok(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=noa["reference_id"],
            to_reference_id=ret["reference_id"])
    a2 = ok(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea["reference_id"],
            to_reference_id=noa["reference_id"])
    assert (a1["link_kind"], a1["outcome"], a2["link_kind"], a2["outcome"]) == ("ASSESSES", "RECORDED", "REASSESSES",
                                                                                 "RECORDED")
    same = ok(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea["reference_id"],
              to_reference_id=noa["reference_id"])
    assert (same["outcome"], same["link_id"]) == ("UNCHANGED", a2["link_id"])
    for frm, to, err in ((rea, ret, "E-INPUT-LINK"), (ret, noa, "E-INPUT-LINK"), (cpa, ret, "E-INPUT-LINK"),
                         (noa, rea, "E-INPUT-LINK"), (rea, rea, "E-INPUT-LINK")):
        assert code(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=frm["reference_id"],
                    to_reference_id=to["reference_id"]) == err, (frm["document_type"], to["document_type"])
    rea2, _, _ = filed(users, cid, "ASSESSMENT_NOTICE", [val("period_end", "2025-12-31")], "REASSESSMENT")
    assert code(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea["reference_id"],
                to_reference_id=rea2["reference_id"]) == "E-STATE-TRANSITION"
    ok(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea2["reference_id"],
       to_reference_id=rea["reference_id"])
    # a notice of another year cannot assess this year's return
    noa26, _, _ = filed(users, cid, "ASSESSMENT_NOTICE", [val("period_end", "2026-12-31")], "ASSESSMENT")
    assert noa26["period"] == "FY2026-12-31"
    assert code(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=noa26["reference_id"],
                to_reference_id=ret["reference_id"]) == "E-CROSS-PERIOD"
    # the period's references with their links; the carryforwards with their sources
    lst = ok(u["OWNER-A"], "reference_list", company_id=cid, period_date="2025-06-01")
    refs = {r["reference_id"]: r for r in lst["references"]}
    assert len(refs) == 5
    assert refs[noa["reference_id"]]["links_to"]["to_reference_id"] == ret["reference_id"]
    assert [x["from_reference_id"] for x in refs[ret["reference_id"]]["linked_from"]] == [noa["reference_id"]]
    assert refs[ret["reference_id"]]["links_to"] is None
    cf = [(c["document_type"], c["kind"], c["amount"], c["source_id"], c["usable"]) for c in lst["carryforwards"]]
    assert sorted(cf) == sorted([("TAX_RETURN", "NON_CAPITAL_LOSS", "3400.00", ret_src["source_id"], True),
                                 ("REASSESSMENT", "NON_CAPITAL_LOSS", "3100.00", rea_src["source_id"], True)])
    assert lst["carryforwards_in"] == []
    nxt = ok(u["OWNER-A"], "reference_list", company_id=cid, period_date="2026-06-01")
    assert nxt["carryforwards_in"] == lst["carryforwards"]
    assert [b["reference_id"] for b in nxt["baseline_from"]] == [cpa["reference_id"]]
    assert nxt["baseline_from"][0]["source_id"] == cpa_src["source_id"]
    # TAX-025: loading the same documents again creates no new record and the version stays
    again = ok(u["OWNER-A"], "reference_register", company_id=cid, record_id=ret_rec["record_id"], document_type="TAX_RETURN")
    assert (again["outcome"], again["reference_id"], again["values_sha256"]) == (
        "UNCHANGED", ret["reference_id"], ret["values_sha256"])
    rer = read(users, cid, ret_src, "TAX_RETURN", [val("period_end", "2025-12-31"),
                                                   val("carryforward.1.kind", "NON_CAPITAL_LOSS", 20),
                                                   val("carryforward.1.amount", "3400.00", 20)], confirm=False)
    assert (rer["outcome"], rer["record_id"]) == ("UNCHANGED", ret_rec["record_id"])
    assert super_sql("SELECT count(*) FROM tfai_reference_document WHERE company_id = %s", [cid]) == [(6,)]
    # TAX-003: a filed value cannot be edited; a different reading of it is raised after finalization
    assert code(u["OWNER-A"], "extraction_submit", company_id=cid, source_id=ret_src["source_id"],
                copy_file_id=ret_src["copy_file_id"], host="claude", model="synthetic-model-1",
                observed_sha256=ret_src["sha256"], supersedes_record_id=ret_rec["record_id"],
                classification={"kind": "TAX_RETURN", "evidence": KIND_EVIDENCE["TAX_RETURN"]},
                values=[val("period_end", "2025-12-31"), val("carryforward.1.amount", "9400.00", 20)]) == \
        "E-PERIOD-FINALIZED"
    other = read(users, cid, ret_src, "TAX_RETURN", [val("period_end", "2025-12-31"),
                                                     val("carryforward.1.kind", "NON_CAPITAL_LOSS", 20),
                                                     val("carryforward.1.amount", "9400.00", 20)])
    assert (other["outcome"], other["code"]) == ("CONFLICT", "E-FACT-CONFLICT")
    pfc = exceptions(cid, "POST_FINALIZATION_CHANGE")
    assert len(pfc) == 1 and pfc[0][1:3] == ("HIGH", "OPEN") and pfc[0][4] == "FISCAL_PERIOD"
    assert pfc[0][3] == {"reference_id": ret["reference_id"], "record_id": ret_rec["record_id"],
                         "new_values_sha256": other["new_values_sha256"]}
    assert super_sql("SELECT values_sha256, record_id::text FROM tfai_reference_document WHERE id = %s",
                     [ret["reference_id"]]) == [(ret["values_sha256"], ret_rec["record_id"])]
    # a chain of reassessments never closes into a cycle
    rea3, _, _ = filed(users, cid, "ASSESSMENT_NOTICE", [val("period_end", "2025-12-31")], "REASSESSMENT")
    rea4, _, _ = filed(users, cid, "ASSESSMENT_NOTICE", [val("period_end", "2025-12-31")], "REASSESSMENT")
    ok(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea4["reference_id"],
       to_reference_id=rea3["reference_id"])
    assert code(u["OWNER-A"], "reference_link_record", company_id=cid, from_reference_id=rea3["reference_id"],
                to_reference_id=rea4["reference_id"]) == "E-INPUT-LINK"
    # nothing rewrites a reference or a link
    for sql in ("UPDATE tfai_reference_document SET period_end = period_end WHERE company_id = %s",
                "UPDATE tfai_reference_link SET recorded_at = recorded_at WHERE company_id = %s",
                "DELETE FROM tfai_reference_document WHERE company_id = %s"):
        assert "E-IMMUTABLE" in str(sql_error(sql, [cid]))


@pytest.mark.req("TAX-003")
def test_a_reference_needs_its_kind_a_bound_active_record_and_a_period_of_its_own_date(users):
    u = users["u"]
    cid = filed_company(users)
    src = pdf(users, cid, "cpa")
    rec = read(users, cid, src, "CPA_FINAL_STATEMENTS", cpa_values())
    for doc_type, err in (("TAX_RETURN", "E-INPUT-KIND"), ("ASSESSMENT", "E-INPUT-KIND"), ("FILED", "E-INPUT")):
        assert code(u["OWNER-A"], "reference_register", company_id=cid, record_id=rec["record_id"],
                    document_type=doc_type) == err
    assert code(u["OWNER-A"], "reference_register", company_id=cid, record_id=str(uuid.uuid4()),
                document_type="TAX_RETURN") == "E-NOT-FOUND"
    # the period comes from the document's own period_end: none, or outside every fiscal period, is refused
    for values in ([val("total", "1.00")], cpa_values(period_end="2031-12-31")):
        r = read(users, cid, pdf(users, cid, "cpa"), "CPA_FINAL_STATEMENTS", values)
        assert code(u["OWNER-A"], "reference_register", company_id=cid, record_id=r["record_id"],
                    document_type="CPA_FINAL_STATEMENTS") == "E-PERIOD-NONE"
    # a reading not bound to the verified bytes is not a reference
    other = pdf(users, cid, "cpa")
    unbound = read(users, cid, other, "CPA_FINAL_STATEMENTS", cpa_values(), observed_sha256="1" * 64,
                   confirm=False)
    assert code(u["OWNER-A"], "reference_register", company_id=cid, record_id=unbound["record_id"],
                document_type="CPA_FINAL_STATEMENTS") == "E-REFERENCE-RECORD"
    # an open year's document may still be corrected before it is registered again ...
    src26 = pdf(users, cid, "cpa")
    r26 = read(users, cid, src26, "CPA_FINAL_STATEMENTS", cpa_values(period_end="2026-12-31"))
    reg26 = ok(u["OWNER-A"], "reference_register", company_id=cid, record_id=r26["record_id"],
               document_type="CPA_FINAL_STATEMENTS")
    assert reg26["period"] == "FY2026-12-31"
    fix = read(users, cid, src26, "CPA_FINAL_STATEMENTS", cpa_values(period_end="2026-12-31"),
               supersedes_record_id=r26["record_id"])
    assert fix["ok"] is True and fix["supersedes_record_id"] == r26["record_id"]
    # ... but its source stays registered with the record it was registered with
    assert code(u["OWNER-A"], "reference_register", company_id=cid, record_id=fix["record_id"],
                document_type="CPA_FINAL_STATEMENTS") == "E-STATE-TRANSITION"
    # another company's record is not found
    b = new_company(users, owner="OWNER-B")
    assert code(u["OWNER-B"], "reference_register", company_id=b, record_id=rec["record_id"],
                document_type="CPA_FINAL_STATEMENTS") == "E-NOT-FOUND"


# ---------------------------------------------------------------- trial balance import
@pytest.mark.req("SET-011")
def test_a_trial_balance_is_read_from_the_named_columns_and_kept_unchanged(users):
    u = users["u"]
    cid = filed_company(users)
    # the header is the first line that holds the named columns; a file without them is refused
    cols = {"account": "Code", "name": "Account", "balance": "Balance"}
    src = register(u["USER-A"], cid, b"Synthetic Books trial balance\n\nCode,Account,Amount\n1000,Cash,1.00\n", "tb-bal.csv",
                   "text/csv", kind="LEDGER_SNAPSHOT")["source_id"]
    assert code(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src, as_of="2025-12-31",
                columns=cols) == "E-MAP-INVALID"
    csv = "Code,Account,Balance\n1000,Cash,\"$10,000.00\"\n2400,Shareholder loan,\"(1,200.00)\"\n,Assets,\n1500,Equipment,\n"
    src = register(u["USER-A"], cid, csv.encode(), "tb-bal2.csv", "text/csv", kind="LEDGER_SNAPSHOT")["source_id"]
    tb = ok(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src, as_of="2025-12-31", columns=cols)
    assert (tb["outcome"], tb["row_count"], tb["period"]) == ("RECORDED", 3, "FY2025-12-31")
    lines = super_sql("SELECT account_code, account_name, debit_minor, credit_minor, source_row "
                      "FROM tfai_ledger_report_line WHERE report_id = %s ORDER BY line_no", [tb["trial_balance_id"]])
    assert lines == [("1000", "Cash", 1_000_000, 0, 2), ("2400", "Shareholder loan", 0, 120_000, 3),
                     ("1500", "Equipment", 0, 0, 5)]
    # the same import again changes nothing; another reading of the same source is refused
    again = ok(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src, as_of="2025-12-31", columns=cols)
    assert (again["outcome"], again["trial_balance_id"], again["lines_sha256"]) == (
        "UNCHANGED", tb["trial_balance_id"], tb["lines_sha256"])
    assert code(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src, as_of="2025-11-30",
                columns=cols) == "E-STATE-TRANSITION"
    # a second trial balance of a filed year with the same figures is no change after finalization (here with a title
    # line above the header, which is skipped: REL-R1-USE-004)
    src2 = register(u["USER-A"], cid, ("Synthetic Books trial balance\n\n" + csv).encode(), "tb-bal3.csv", "text/csv",
                    kind="LEDGER_SNAPSHOT")["source_id"]
    same = ok(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=src2, as_of="2025-12-31", columns=cols)
    assert same["lines_sha256"] == tb["lines_sha256"] and same["post_finalization_exception_id"] is None
    assert exceptions(cid, "POST_FINALIZATION_CHANGE") == []
    # refusals
    stmt = register(u["USER-A"], cid, b"date,description,amount\n", "st.csv", "text/csv")["source_id"]
    for kw, err in ((dict(source_id=stmt, columns=cols), "E-INPUT-KIND"),
                    (dict(source_id=src2, columns=dict(cols, debit="Balance")), "E-INPUT"),
                    (dict(source_id=src2, columns={"account": "Code"}), "E-INPUT"),
                    (dict(source_id=src2, columns=dict(cols, memo="Account")), "E-INPUT"),
                    (dict(source_id=src2, columns=cols, as_of="2025-13-01"), "E-INPUT"),
                    (dict(source_id=src2, columns=cols, currency="XXX"), "E-CURRENCY"),
                    (dict(source_id=str(uuid.uuid4()), columns=cols), "E-NOT-FOUND")):
        kw.setdefault("as_of", "2025-12-31")
        assert code(u["OWNER-A"], "trial_balance_import", company_id=cid, **kw) == err, kw
    bad = register(u["USER-A"], cid, b"Code,Balance\n1000,ten\n", "tb-bad.csv", "text/csv",
                   kind="LEDGER_SNAPSHOT")["source_id"]
    assert code(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=bad, as_of="2025-12-31",
                columns={"account": "Code", "balance": "Balance"}) == "E-INPUT-AMOUNT"
    neg = register(u["USER-A"], cid, b"Code,Dr,Cr\n1000,-5.00,\n", "tb-neg.csv", "text/csv",
                   kind="LEDGER_SNAPSHOT")["source_id"]
    assert code(u["OWNER-A"], "trial_balance_import", company_id=cid, source_id=neg, as_of="2025-12-31",
                columns={"account": "Code", "debit": "Dr", "credit": "Cr"}) == "E-INPUT-AMOUNT"
    assert super_sql("SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s", [cid]) == [(2,)]
    # immutable
    for sql in ("UPDATE tfai_ledger_report_line SET debit_minor = 1 WHERE company_id = %s",
                "UPDATE tfai_ledger_report SET row_count = 9 WHERE company_id = %s",
                "DELETE FROM tfai_ledger_report_line WHERE company_id = %s"):
        assert "E-IMMUTABLE" in str(sql_error(sql, [cid]))


# ---------------------------------------------------------------- the migration itself
PATCHED = ("public.tfai_extraction_submit_do(uuid,bigint,jsonb)", "public.tfai_extraction_submit_keyed(uuid,bigint,jsonb)",
           "public.tfai_expected_slot(uuid,uuid,text,uuid,text,date,date)",
           "public.tfai_coverage_json(uuid,public.tfai_fiscal_period)",
           "public.tfai_intake_run_close_do(uuid,bigint,jsonb)", "public.tfai_expected_kinds()")


@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_reference_or_trial_balance_exists(tmp_path_factory, bootstrapped):
    t = Inst("wp04d", tmp_path_factory.mktemp("wp04d-reverse")).install()

    def defs():
        return {f: t.sql("SELECT pg_get_functiondef(%s::regprocedure)", [f])[0][0] for f in PATCHED}

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname IN ('tfai_ledger_report', 'tfai_ledger_report_line', "
                     "'tfai_reference_document', 'tfai_reference_link', 'tfai_opening_baseline')), "
                     "(SELECT count(*) FROM tfai_tool WHERE name IN ('trial_balance_import', 'reference_register', "
                     "'reference_link_record', 'reference_list', 'opening_baseline_evaluate', 'opening_baseline_get')), "
                     "(SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text ~ 'ledger_report|reference_|opening_base'), "
                     "position('TAX_RETURN' IN (SELECT pg_get_constraintdef(oid) FROM pg_constraint "
                     "WHERE conname = 'tfai_extraction_record_kind_check')) > 0, "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname = 'tfai_reference_supersede_guard')")[0]

    at22 = defs()
    assert state() == ("60", 5, 6, 5, True, 1)
    assert all("TAX_RETURN" in d or "WP-04 D" in d or "trial_balance_import" in d for d in at22.values())
    res = t.manage("migrate", "--database", "operator", "banking", "0005_wp04_coverage", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("19", 0, 0, 0, False, 0)
    at19 = defs()
    assert all("TAX_RETURN" not in d and "WP-04 D" not in d and "trial_balance_import" not in d for d in at19.values())
    assert "('TRIAL_BALANCE', 'LEDGER', false," in at19["public.tfai_expected_kinds()"]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("60", 5, 6, 5, True, 1) and defs() == at22
    # with a trial balance kept, the reverse is refused and nothing changes
    pw = tmp_path_factory.mktemp("wp04d-pw") / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    t.manage("tfai_bootstrap", "--email", synth_email("first-wp04d"), "--password-file", str(pw))
    owner = t.user("owner-d")
    t.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = t.ok(owner, "company_create", legal_name="CO-D Synthetic")["company_id"]
    src = t.register(owner, cid, b"Code,Balance\n1000,10.00\n", "tb.csv", media="text/csv", kind="LEDGER_SNAPSHOT")
    t.ok(owner, "trial_balance_import", company_id=cid, source_id=src, as_of="2025-12-31",
         columns={"account": "Code", "balance": "Balance"})
    res = t.manage("migrate", "--database", "operator", "banking", "0005_wp04_coverage", check=False)
    assert res.returncode != 0 and "E-REFERENCE-HISTORY" in res.stdout + res.stderr
    # the later increment E and G migrations (no history of their own) were reversed first; nothing of increment D
    # changed (increment G's own patch of the extraction tool is reversed with it, and WP-06 A's list of delivered
    # ledger kinds with WP-06 A)
    at20 = defs()
    assert state() == ("20", 5, 6, 5, True, 1)
    later = (PATCHED[0], PATCHED[2], "public.tfai_expected_kinds()")  # PATCHED[2]: the shared statement day (UL-068, 0035)
    assert {f: d for f, d in at20.items() if f not in later} == {f: d for f, d in at22.items() if f not in later}
    assert "('GL_DETAIL', 'LEDGER', false, 'WP-06')" in at20["public.tfai_expected_kinds()"]
    assert "('GL_DETAIL', 'LEDGER', true, 'WP-06 ledger_report_import')" in at22["public.tfai_expected_kinds()"]
    assert "tfai_statement_abuts" not in at20[PATCHED[2]] and "tfai_statement_abuts" in at22[PATCHED[2]]
    assert "TAX_RETURN" in at20[PATCHED[0]] and "WP-04 G" not in at20[PATCHED[0]] and "WP-04 G" in at22[PATCHED[0]]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("60", 5, 6, 5, True, 1) and defs() == at22
